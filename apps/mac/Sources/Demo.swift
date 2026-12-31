import AppKit
import SwiftUI

/// Walks through made-up states and asks the script beside it for a picture of each.
@main
enum Demo {
    static var out = URL(fileURLWithPath: "/tmp")
    static let model = Model()
    static var home: MainWindow!
    static var status: StatusMenu!
    static var extra: NSWindow?

    static func main() {
        let args = CommandLine.arguments
        if args.count > 2, args[1] == "--iconset" { return iconset(URL(fileURLWithPath: args[2])) }
        if args.count > 2, args[1] == "--ask" {
            let p = Process(); p.executableURL = URL(fileURLWithPath: args[2]); try? p.run(); return p.waitUntilExit()
        }
        out = URL(fileURLWithPath: args.count > 1 ? args[1] : "/tmp/shots")
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.applicationIconImage = Brand.icon(512)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { Task { await run(only: args.dropFirst(2).first) } }
        app.run()
    }

    static func iconset(_ dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for points in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let px = points * scale
                let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                Brand.icon(CGFloat(px)).draw(in: NSRect(x: 0, y: 0, width: px, height: px))
                NSGraphicsContext.restoreGraphicsState()
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
            }
        }
    }

    static func pause(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }

    /// Rectangles are in points from the top left of the main screen, as screencapture counts them.
    static func ask(_ name: String, _ rect: CGRect) async {
        let request = out.appendingPathComponent(name + ".req"), done = out.appendingPathComponent(name + ".png")
        try? "\(Int(rect.minX)),\(Int(rect.minY)),\(Int(rect.width)),\(Int(rect.height))".write(to: request, atomically: true, encoding: .utf8)
        for _ in 0..<80 { if FileManager.default.fileExists(atPath: done.path) { break }; await pause(0.1) }
    }

    static func around(_ window: NSWindow, _ margin: CGFloat = 44) -> CGRect {
        let f = window.frame, top = NSScreen.screens[0].frame.maxY
        return CGRect(x: f.minX, y: top - f.maxY, width: f.width, height: f.height).insetBy(dx: -margin, dy: -margin)
    }

    static func reset() {
        model.place = .home; model.pause = .off; model.browserOn = true; model.appsOn = true
        model.granted = Set(Permission.allCases); model.guiding = nil; model.firstStart = false; model.serverUp = true
        model.connected = 2; model.working = 1; model.agentDisplay = false
        model.picking = false; model.dropping = nil; model.hovered = nil; model.search = ""
        model.apps = ["com.apple.Notes", "com.apple.iCal", "com.apple.Maps", "com.apple.reminders", "com.apple.Music", "com.apple.freeform"].compactMap(AppItem.init(id:))
        model.openApps = ["com.apple.finder", "com.apple.Safari", "com.apple.Notes"].compactMap(AppItem.init(id:))
        model.otherApps = ["com.apple.iCal", "com.apple.Photos", "com.apple.TextEdit"].compactMap(AppItem.init(id:))
        model.blockedApps = ["com.apple.mail", "com.apple.Passwords", "com.apple.Terminal"].compactMap(AppItem.init(id:))
    }

    static func run(only: String?) async {
        reset()
        home = MainWindow(model: model)
        status = StatusMenu(model: model)
        status.front = AppItem(id: "com.apple.Photos")
        home.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        home.window?.makeKeyAndOrderFront(nil)
        await pause(1)
        model.alwaysMove = true
        for dark in [false, true] {
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            theme(dark)
            for (name, setup) in states {
                reset(); setup(); home.arrange()
                home.window?.center()
                NSApp.activate(ignoringOtherApps: true); home.window?.makeKeyAndOrderFront(nil)
                await pause(name == "picker" ? 1.6 : 1.1)
                await ask("\(name)-\(dark ? "dark" : "light")", around(home.window!))
                model.picking = false
                await pause(0.3)
            }
            await film(dark)
            home.window?.orderOut(nil)
            await menus(dark)
            await guide(dark)
            await compact(dark)
            home.window?.makeKeyAndOrderFront(nil)
        }
        try? "ok".write(to: out.appendingPathComponent("finished"), atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }

    /// The whole desktop follows, so that the menu bar and System Settings match.
    static func theme(_ dark: Bool) {
        if let lib = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW), let f = dlsym(lib, "SLSSetAppearanceThemeLegacy") {
            unsafeBitCast(f, to: (@convention(c) (Bool) -> Void).self)(dark)
        }
        let size = NSSize(width: 1600, height: 1000)
        let image = NSImage(size: size, flipped: false) { r in
            let colors: [NSColor] = dark ? [NSColor(red: 0.10, green: 0.13, blue: 0.20, alpha: 1), NSColor(red: 0.22, green: 0.20, blue: 0.32, alpha: 1)] : [NSColor(red: 0.70, green: 0.80, blue: 0.90, alpha: 1), NSColor(red: 0.87, green: 0.82, blue: 0.90, alpha: 1)]
            NSGradient(colors: colors)!.draw(in: r, angle: 35)
            return true
        }
        let file = out.appendingPathComponent("wall-\(dark).tiff")
        try? image.tiffRepresentation?.write(to: file)
        for screen in NSScreen.screens { try? NSWorkspace.shared.setDesktopImageURL(file, for: screen, options: [:]) }
    }

    static let states: [(String, () -> Void)] = [
        ("home", {}),
        ("idle", { model.working = 0; model.browserOn = false }),
        ("paused", { model.pause = .until(Date().addingTimeInterval(41 * 60), length: 3600) }),
        ("paused-open", { model.pause = .forever }),
        ("missing", { model.granted = []; model.working = 0 }),
        ("missing-guiding", { model.granted = []; model.guiding = .accessibility; model.working = 0 }),
        ("stopped", { model.serverUp = false }),
        ("apps", { model.place = .apps; model.hovered = "com.apple.Maps" }),
        ("empty", { model.place = .apps; model.apps = [] }),
        ("picker", { model.place = .apps; model.picking = true }),
        ("drop", { model.place = .apps; model.dropping = AppItem(id: "com.apple.Photos") }),
        ("settings", { model.place = .settings }),
        ("welcome", { model.firstStart = true; model.granted = [] }),
        ("welcome-half", { model.firstStart = true; model.granted = [.accessibility] }),
        ("welcome-done", { model.firstStart = true }),
    ]

    /// Ten seconds of the window in use, for the movement that pictures can't show.
    static func film(_ dark: Bool) async {
        reset(); home.arrange()
        await pause(0.5)
        let rect = around(home.window!)
        let steps: Task<Void, Never> = Task {
            await pause(3)
            model.pauseFor(minutes: 0.15); await pause(3)
            model.resume(); await pause(1.6)
            model.place = .apps; await pause(1.2)
            withAnimation(.snappy) { model.hovered = "com.apple.Maps" }; await pause(0.9)
            if let app = model.apps.first(where: { $0.id == "com.apple.Maps" }) { model.remove(app) }
        }
        await ask("film-\(dark ? "dark" : "light")", rect)
        await pause(4); await steps.value
    }

    static func menus(_ dark: Bool) async {
        for (name, setup) in [("warmup", {}), ("menu", {}), ("menu-paused", { model.pause = .until(Date().addingTimeInterval(41 * 60), length: 3600) }), ("menu-missing", { model.granted = [] })] as [(String, () -> Void)] {
            reset(); setup(); status.refresh()
            await pause(0.4)
            guard let button = status.item.button, let w = button.window else { continue }
            let rect = CGRect(x: NSScreen.screens[0].frame.maxX - 400, y: 0, width: 400, height: 450)
            let menu = status.item.menu!
            // The open menu blocks this function, so a second thread asks for the picture and closes it.
            let target = out
            let label = "\(name)-\(dark ? "dark" : "light")"
            Thread.detachNewThread {
                Thread.sleep(forTimeInterval: 2)
                try? "\(Int(rect.minX)),0,\(Int(rect.width)),\(Int(rect.height))".write(to: target.appendingPathComponent(label + ".req"), atomically: true, encoding: .utf8)
                for _ in 0..<80 { if FileManager.default.fileExists(atPath: target.appendingPathComponent(label + ".png").path) { break }; Thread.sleep(forTimeInterval: 0.1) }
                RunLoop.main.perform(inModes: [.common, .eventTracking]) { MainActor.assumeIsolated { menu.cancelTracking() } }
                CFRunLoopWakeUp(CFRunLoopGetMain())
            }
            button.performClick(nil)
            await pause(0.4)
        }
    }

    static func panel(_ view: some View, radius: CGFloat, shadow: Bool = true) -> NSPanel {
        let host = NSHostingView(rootView: view)
        host.frame.size = host.fittingSize
        let panel = KeyPanel(contentRect: host.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = shadow; panel.level = .floating
        panel.contentView = host
        return panel
    }

    static func guide(_ dark: Bool) async {
        reset()
        NSWorkspace.shared.open(Permission.accessibility.settings)
        await pause(dark ? 4 : 14)
        guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.apple.systempreferences" }),
              let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]] else { return }
        let frames = list.compactMap { info -> CGRect? in
            guard info[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier, info[kCGWindowLayer as String] as? Int == 0, let b = info[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: b)
        }
        guard let bounds = frames.max(by: { $0.width * $0.height < $1.width * $1.height }) else { return }
        let panel = panel(GuidePanel(permission: .accessibility), radius: 24)
        let top = NSScreen.screens[0].frame.maxY
        let x = bounds.minX + 230 + (bounds.width - 230 - panel.frame.width) / 2
        // Right under the list, where the panel of today finds it through Accessibility.
        panel.setFrameOrigin(NSPoint(x: x, y: top - bounds.minY - bounds.height * (ProcessInfo.processInfo.operatingSystemVersion.majorVersion > 26 ? 0.892 : 0.825) - panel.frame.height - 12))
        panel.orderFrontRegardless()
        await pause(1)
        await ask("guide-\(dark ? "dark" : "light")", bounds.insetBy(dx: -44, dy: -44).union(CGRect(x: x, y: bounds.maxY, width: 100, height: panel.frame.height + 50)))
        panel.orderOut(nil)
        if dark { app.terminate() } else { app.hide() }
        await pause(0.5)
        let later = Demo.panel(GuidePanel(permission: .accessibility, steps: true), radius: 24)
        later.center(); later.orderFrontRegardless(); await pause(0.8)
        await ask("guide-steps-\(dark ? "dark" : "light")", around(later, 30))
        later.orderOut(nil)
    }

    static func compact(_ dark: Bool) async {
        NSApp.activate(ignoringOtherApps: true)
        for (name, setup, more) in [("b-menu", {}, false), ("b-paused", { model.pause = .until(Date().addingTimeInterval(41 * 60), length: 3600) }, false)] as [(String, () -> Void, Bool)] {
            reset(); setup(); status.refresh()
            let p = panel(CompactPanel(model: model, more: more).modifier(PanelGlass(radius: 26)).shadow(color: .black.opacity(0.18), radius: 14, y: 6).padding(30), radius: 26, shadow: false)
            guard let w = status.item.button?.window else { return }
            let top = NSScreen.screens[0].frame.maxY
            p.setFrameOrigin(NSPoint(x: w.frame.midX - p.frame.width / 2, y: w.frame.minY - p.frame.height + 24))
            p.orderFrontRegardless(); p.makeKey()
            await pause(0.8)
            await ask("\(name)-\(dark ? "dark" : "light")", CGRect(x: p.frame.minX - 10, y: 0, width: p.frame.width + 20, height: top - p.frame.minY + 10))
            p.orderOut(nil)
        }
        reset()
        let host = NSHostingView(rootView: CompactPanel(model: model, window: true, more: true).padding(.top, 34).ignoresSafeArea().background { Wash() })
        host.frame.size = host.fittingSize
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.titleVisibility = .hidden; window.titlebarAppearsTransparent = true
        window.contentView = host; window.center(); window.makeKeyAndOrderFront(nil)
        await pause(1)
        await ask("b-window-\(dark ? "dark" : "light")", around(window))
        window.orderOut(nil)
    }
}

final class KeyPanel: NSPanel { override var canBecomeKey: Bool { true } }
