import AppKit
import ServiceManagement
import SwiftUI

@main
enum Main {
    static func main() {
        // The helper can end at any moment. Writing to it then must not end this app too.
        signal(SIGPIPE, SIG_IGN)
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = Model(helper: Helper(), approver: OwnerApproval())
    private var window: MainWindow?
    private var menu: StatusMenu?
    private var guide: Guide?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let other = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "").first(where: { $0 != .current }),
           let url = other.bundleURL {
            // `open -n` and the like: show the window of the one that runs.
            return NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, _ in DispatchQueue.main.async { NSApp.terminate(nil) } }
        }
        NSApp.mainMenu = MainMenu.make(self)
        let guide = Guide(model: model) { [weak self] in self?.showWindow() }
        self.guide = guide
        model.guide = { [weak guide] in guide?.show($0, from: $1) }
        menu = StatusMenu(model: model) { [weak self] in self?.showWindow($0) }
        followMenuBarIcon()
        showNotes()

        let event = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = event?.eventID == AEEventID(kAEOpenApplication) && event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
        if atLogin || CommandLine.arguments.contains("--background") {
            NSApp.setActivationPolicy(.accessory)
            if !model.menuBarIcon { return NSApp.terminate(nil) }
        } else {
            showWindow()
        }
        Task {
            await model.refresh()
            await model.check()
            if model.hasMacApps && model.macAppsOn && model.missing.count == Permission.allCases.count && !UserDefaults.standard.bool(forKey: "welcomed") { model.welcoming = true }
            model.ready = true
            await model.live()
        }
    }

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWindow()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { !model.menuBarIcon }

    func showWindow(_ place: Place? = nil) {
        if let place { model.place = place }
        let window = window ?? MainWindow(model: model)
        self.window = window
        NSApp.setActivationPolicy(.regular)
        window.showWindow(nil)
        window.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Something chosen in the menu failed: say so in the window.
    private func showNotes() {
        let note = withObservationTracking { model.note } onChange: { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.showNotes() } }
        }
        if note != nil && !model.visible { showWindow() }
    }

    /// The icon also starts with the Mac. Without it, FreeUse only runs while its window is open.
    private func followMenuBarIcon() {
        let on = withObservationTracking { model.menuBarIcon } onChange: { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.followMenuBarIcon() } }
        }
        menu?.item.isVisible = on
        guard UserDefaults.standard.object(forKey: "opensAtLogin") as? Bool != on, Bundle.main.bundlePath.contains("/Applications/") else { return }
        // Once per change of the switch, so that a "no" in System Settings stays a no.
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            UserDefaults.standard.set(on, forKey: "opensAtLogin")
        } catch { NSLog("FreeUse cannot change whether it opens at login: \(error)") }
    }

    @objc func open(_ sender: NSMenuItem) { showWindow(Place.allCases[sender.tag]) }
}

extension Model {
    func showLog() {
        guard let log = status?.log else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: log))
    }
}

struct RootView: View {
    let model: Model
    var body: some View {
        ZStack {
            Wash(muted: model.paused || model.trouble != nil || model.status != nil && !model.serverUp)
            if model.trouble != nil { TroublePage(model: model).transition(.opacity) }
            else if !model.ready { Color.clear }
            else if model.welcoming { WelcomePage(model: model).transition(.opacity) }
            else {
                switch model.place {
                case .home: HomePage(model: model)
                case .apps: AppsPage(model: model)
                case .settings: SettingsPage(model: model)
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let note = model.note {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Brand.warn).accessibilityHidden(true)
                    Text(note).font(.system(size: 13, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                    Button { model.note = nil } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).frame(width: 24, height: 24).contentShape(.rect) }
                        .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Dismiss")
                }
                .padding(.leading, 16).padding(.trailing, 10).padding(.vertical, 9)
                .background(Brand.base, in: .rect(cornerRadius: 16)).card(16)
                .padding(.horizontal, 40).padding(.bottom, 44)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .onAppear { AccessibilityNotification.Announcement(note).post() }
            }
        }
        .animation(.smooth(duration: 0.28), value: model.place)
        .animation(.snappy, value: model.note)
        .frame(width: MainWindow.size.width).frame(maxHeight: .infinity)
        .onDrop(of: [.fileURL], delegate: AppDrop(model: model))
    }
}

/// The three places sit in the toolbar, where macOS draws them on glass.
final class MainWindow: NSWindowController, NSToolbarDelegate, NSWindowDelegate {
    static let size = NSSize(width: 780, height: 660)
    private let model: Model
    private let tabs = NSToolbarItem.Identifier("places")
    private var group: NSToolbarItemGroup?

    init(model: Model) {
        self.model = model
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "FreeUse"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        super.init(window: window)
        let host = NSHostingView(rootView: RootView(model: model))
        host.sizingOptions = []
        window.contentView = host
        window.setContentSize(Self.size)
        window.center()
        window.setFrameAutosaveName("FreeUse")
        window.delegate = self
        arrange()
    }

    required init?(coder: NSCoder) { nil }

    func windowDidChangeOcclusionState(_ notification: Notification) { model.visible = window?.occlusionState.contains(.visible) == true }

    func windowWillClose(_ notification: Notification) {
        model.visible = false
        if model.welcoming { model.welcoming = false }
        if model.menuBarIcon { NSApp.setActivationPolicy(.accessory) }
    }

    private func arrange() {
        guard let window else { return }
        let id = model.welcoming ? "welcome" : "main"
        if window.toolbar?.identifier != id {
            // An empty one keeps the same corners and the same place for the window buttons.
            let toolbar = NSToolbar(identifier: id)
            if id == "main" {
                toolbar.delegate = self
                toolbar.displayMode = .iconOnly
                toolbar.allowsUserCustomization = false
                toolbar.centeredItemIdentifiers = [tabs]
            }
            window.toolbar = toolbar
            window.toolbarStyle = .unified
            window.setContentSize(Self.size)
        }
        group?.selectedIndex = Place.allCases.firstIndex(of: model.place)!
        withObservationTracking { _ = (model.place, model.welcoming) } onChange: { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self else { return }
                if !self.model.welcoming && self.window?.toolbar?.identifier == "welcome" { UserDefaults.standard.set(true, forKey: "welcomed") }
                self.arrange()
            } }
        }
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard id == tabs else { return nil }
        let group = NSToolbarItemGroup(itemIdentifier: id, titles: Place.allCases.map(\.rawValue), selectionMode: .selectOne, labels: nil, target: self, action: #selector(pick))
        group.controlRepresentation = .expanded
        group.selectedIndex = Place.allCases.firstIndex(of: model.place)!
        self.group = group
        return group
    }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [tabs] }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [tabs] }

    @objc private func pick(_ sender: NSToolbarItemGroup) { model.place = Place.allCases[sender.selectedIndex] }
}

/// What the menu bar shows while the window is in front.
enum MainMenu {
    static func make(_ delegate: AppDelegate) -> NSMenu {
        let main = NSMenu()
        func menu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
            let menu = NSMenu(title: title)
            menu.items = items
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.submenu = menu
            main.addItem(item)
            return menu
        }
        func item(_ title: String, _ action: Selector, _ key: String = "", _ more: NSEvent.ModifierFlags = []) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = more.union(.command)
            return item
        }
        func place(_ title: String, _ index: Int, _ key: String) -> NSMenuItem {
            let entry = item(title, #selector(AppDelegate.open(_:)), key)
            entry.target = delegate
            entry.tag = index
            return entry
        }
        _ = menu("FreeUse", [
            item("About FreeUse", #selector(NSApplication.orderFrontStandardAboutPanel(_:))), .separator(),
            place("Settings…", 2, ","), .separator(),
            item("Hide FreeUse", #selector(NSApplication.hide(_:)), "h"), item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", .option), .separator(),
            item("Quit FreeUse", #selector(NSApplication.terminate(_:)), "q"),
        ])
        _ = menu("Edit", [
            item("Undo", Selector(("undo:")), "z"), item("Redo", Selector(("redo:")), "z", .shift), .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"), item("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])
        _ = menu("View", Place.allCases.enumerated().map { place($1.rawValue, $0, "\($0 + 1)") })
        NSApp.windowsMenu = menu("Window", [
            item("Close", #selector(NSWindow.performClose(_:)), "w"), item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
        ])
        return main
    }
}
