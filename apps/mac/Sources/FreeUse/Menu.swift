import AppKit
import SwiftUI

struct MenuHeader: View {
    let model: Model
    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: Brand.icon(38)).saturation(model.paused || model.trouble != nil ? 0.12 : 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.headline).font(.system(size: 13, weight: .bold))
                Text(line).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 21).padding(.trailing, 12).padding(.vertical, 5).frame(width: 290)
        .accessibilityElement(children: .combine)
    }

    private var line: String {
        if model.trouble != nil || !model.serverUp { return "Open FreeUse to see why" }
        if model.paused { return "Nothing new can start" }
        return model.needsPermission ? "macOS asks again after an update" : model.activity
    }
}

/// The icon in the menu bar and its menu. The pictures and the switches follow macOS's own Focus and Wi-Fi menus.
final class StatusMenu: NSObject, NSMenuDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let model: Model
    private let showWindow: (Place?) -> Void
    private var watch: NSKeyValueObservation?

    init(model: Model, showWindow: @escaping (Place?) -> Void) {
        self.model = model
        self.showWindow = showWindow
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        item.autosaveName = "FreeUse"
        item.behavior = .removalAllowed
        // Dragging it out of the menu bar is the same as the switch in Settings.
        watch = item.observe(\.isVisible, options: [.new]) { [weak self] _, change in
            let shown = change.newValue
            DispatchQueue.main.async { MainActor.assumeIsolated {
                if let self, let shown, shown == self.item.isVisible, self.model.menuBarIcon != shown { self.model.menuBarIcon = shown }
            } }
        }
        follow()
    }

    private func follow() {
        withObservationTracking {
            item.button?.image = Brand.glyph(model.glyph)
            item.button?.setAccessibilityLabel("FreeUse: \(model.headline)")
            item.button?.toolTip = model.headline
        } onChange: { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.follow() } }
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        model.wake()
        fill(menu, front: NSWorkspace.shared.menuBarOwningApplication)
    }

    func fill(_ menu: NSMenu, front: NSRunningApplication?) {
        menu.removeAllItems()
        let header = NSMenuItem(title: model.headline, action: nil, keyEquivalent: "")
        let view = NSHostingView(rootView: MenuHeader(model: model))
        view.frame.size = view.fittingSize
        header.view = view
        menu.addItem(header)
        menu.addItem(.separator())
        func add(_ title: String, _ image: NSImage?, subtitle: String? = nil, key: String = "", on: Bool? = nil, _ act: @escaping () -> Void) {
            let item = Entry(title, key, act)
            item.image = image
            if let subtitle, #available(macOS 14.4, *) { item.subtitle = subtitle }
            if let on { item.state = on ? .on : .off }
            item.showPicture()
            menu.addItem(item)
        }
        let model = model
        if model.trouble == nil, model.status != nil {
            if model.needsPermission && !model.paused {
                add("Allow Mac Apps Again…", Brand.disc("hand.raised.fill", .systemOrange)) { [showWindow] in showWindow(.home) }
                menu.addItem(.separator())
            }
            if model.paused {
                add("Resume…", Brand.disc("play.fill", .controlAccentColor)) { model.change(.resume) }
                if model.pause != .forever { add("Stay Paused Until I Resume", Brand.disc("pause.fill", nil)) { model.change(.pause(minutes: nil)) } }
            } else {
                menu.addItem(.sectionHeader(title: "Pause Agents"))
                add("For 15 Minutes", Brand.disc("cup.and.saucer.fill", nil)) { model.change(.pause(minutes: 15)) }
                add("For 1 Hour", Brand.disc("clock.fill", nil)) { model.change(.pause(minutes: 60)) }
                add("Until I Resume", Brand.disc("pause.fill", nil)) { model.change(.pause(minutes: nil)) }
            }
            menu.addItem(.separator())
            menu.addItem(.sectionHeader(title: model.paused ? "When You Resume" : "Agents Can Use"))
            if model.hasBrowser {
                let on = model.browserOn
                add("Browser", Brand.disc("globe", on ? .controlAccentColor : nil), on: on) { model.change(.browser(!on)) }
            }
            if model.hasMacApps {
                let on = model.macAppsOn
                add("Mac Apps", Brand.disc("macwindow.on.rectangle", on ? .controlAccentColor : nil), on: on) { model.change(.macApps(!on)) }
            }
            if model.hasMacApps, let id = front?.bundleIdentifier, front?.activationPolicy == .regular, !model.isBlocked(id), !model.isAllowed(id) {
                let app = AppItem(id: id)
                let icon = app.icon.copy() as! NSImage
                icon.size = NSSize(width: 24, height: 24)
                add("Allow “\(app.name)”…", icon) { model.allow(app) }
            }
            menu.addItem(.separator())
        }
        add("Open FreeUse", nil, key: ",") { [showWindow] in showWindow(nil) }
        add("Quit FreeUse", nil, subtitle: "Agents can go on without it", key: "q") { NSApp.terminate(nil) }
    }

    final class Entry: NSMenuItem {
        private let act: () -> Void
        init(_ title: String, _ key: String, _ act: @escaping () -> Void) {
            self.act = act
            super.init(title: title, action: #selector(run), keyEquivalent: key)
            target = self
        }
        required init(coder: NSCoder) { fatalError() }
        @objc private func run() { act() }

        /// macOS 27 hides pictures in menus unless an app asks for them. Older SDKs do not know the property.
        func showPicture() {
            let set = Selector(("setPreferredImageVisibility:"))
            guard image != nil, responds(to: set) else { return }
            typealias Setter = @convention(c) (NSMenuItem, Selector, Int) -> Void
            unsafeBitCast(method(for: set), to: Setter.self)(self, set, Self.visible)
        }
        private static let visible = 1
    }
}
