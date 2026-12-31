import AppKit
import SwiftUI

struct RootView: View {
    let model: Model
    var body: some View {
        ZStack {
            Wash(muted: model.paused || !model.serverUp)
            if model.firstStart { WelcomePage(model: model).transition(.opacity) }
            else {
                switch model.place {
                case .home: HomePage(model: model)
                case .apps: AppsPage(model: model)
                case .settings: SettingsPage(model: model)
                }
            }
        }
        .animation(.smooth(duration: 0.28), value: model.place)
        .frame(width: MainWindow.size.width).frame(maxHeight: .infinity)
    }
}

/// The three places sit in the toolbar, where macOS draws them on glass.
final class MainWindow: NSWindowController, NSToolbarDelegate {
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
        arrange()
    }

    required init?(coder: NSCoder) { nil }

    func arrange() {
        guard let window else { return }
        if model.firstStart {
            // An empty one keeps the same corners and the same place for the window buttons.
            window.toolbar = NSToolbar(identifier: "first"); window.toolbarStyle = .unified; window.setContentSize(Self.size); return
        }
        if window.toolbar?.identifier != "main" {
            let toolbar = NSToolbar(identifier: "main")
            toolbar.delegate = self
            toolbar.displayMode = .iconOnly
            toolbar.allowsUserCustomization = false
            toolbar.centeredItemIdentifiers = [tabs]
            window.toolbar = toolbar
            window.toolbarStyle = .unified
        }
        group?.selectedIndex = Place.allCases.firstIndex(of: model.place)!
        window.setContentSize(Self.size)
        withObservationTracking { _ = (model.place, model.firstStart) } onChange: { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.arrange() } }
        }
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard id == tabs else { return nil }
        let group = NSToolbarItemGroup(itemIdentifier: id, titles: Place.allCases.map(\.rawValue), selectionMode: .selectOne, labels: nil, target: self, action: #selector(pick))
        group.controlRepresentation = .expanded
        self.group = group
        return group
    }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [tabs] }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [tabs] }

    @objc private func pick(_ sender: NSToolbarItemGroup) { model.place = Place.allCases[sender.selectedIndex] }
}

struct MenuHeader: View {
    let model: Model
    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: Brand.icon(38)).saturation(model.paused ? 0.12 : 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.headline).font(.system(size: 13, weight: .bold))
                Text(model.needsPermission && !model.paused ? "macOS asks again after an update" : model.paused ? "Nothing new can start" : model.activity)
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 21).padding(.trailing, 12).padding(.vertical, 5).frame(width: 290)
    }
}

final class StatusMenu: NSObject {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let model: Model
    var front: AppItem?

    init(model: Model) {
        self.model = model
        super.init()
        refresh()
    }

    func refresh() {
        item.button?.image = Brand.glyph(model.glyph)
        item.button?.setAccessibilityLabel("FreeUse: \(model.headline)")
        item.menu = menu()
    }

    private func menu() -> NSMenu {
        let menu = NSMenu()
        let header = NSMenuItem()
        let view = NSHostingView(rootView: MenuHeader(model: model))
        view.frame.size = view.fittingSize
        header.view = view
        menu.addItem(header)
        menu.addItem(.separator())
        func add(_ title: String, _ image: NSImage?, _ subtitle: String? = nil, key: String = "", on: Bool? = nil) {
            let item = NSMenuItem(title: title, action: #selector(noop), keyEquivalent: key)
            item.target = self
            item.image = image
            if let subtitle, #available(macOS 14.4, *) { item.subtitle = subtitle }
            if let on { item.state = on ? .on : .off }
            #if compiler(>=6.4)
            if #available(macOS 27, *) { item.preferredImageVisibility = .visible }
            #endif
            menu.addItem(item)
        }
        if model.needsPermission && !model.paused {
            add("Allow Mac Apps Again…", Brand.disc("hand.raised.fill", .systemOrange))
            menu.addItem(.separator())
        }
        if model.paused {
            add("Resume…", Brand.disc("play.fill", .controlAccentColor))
            if model.pause != .forever { add("Stay Paused Until I Resume", Brand.disc("pause.fill", nil)) }
        } else {
            menu.addItem(.sectionHeader(title: "Pause Agents"))
            add("For 15 Minutes", Brand.disc("cup.and.saucer.fill", nil))
            add("For 1 Hour", Brand.disc("clock.fill", nil))
            add("Until I Resume", Brand.disc("pause.fill", nil))
        }
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: model.paused ? "When You Resume" : "Agents Can Use"))
        add("Browser", Brand.disc("globe", model.browserOn ? .controlAccentColor : nil), on: model.browserOn)
        add("Mac Apps", Brand.disc("macwindow.on.rectangle", model.appsOn ? .controlAccentColor : nil), on: model.appsOn)
        if let front {
            let icon = front.icon.copy() as! NSImage
            icon.size = NSSize(width: 24, height: 24)
            add("Allow “\(front.name)”…", icon)
        }
        menu.addItem(.separator())
        add("Open FreeUse", nil, key: ",")
        add("Quit FreeUse", nil, "Agents can go on without it", key: "q")
        return menu
    }

    @objc private func noop() {}
}
