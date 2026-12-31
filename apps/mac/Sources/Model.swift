import AppKit
import SwiftUI

enum Permission: String, CaseIterable, Identifiable {
    case accessibility, screenshots
    var id: Self { self }
    var title: String { self == .accessibility ? "Control apps" : "See the screen" }
    var why: String { self == .accessibility ? "Lets agents click and type in the apps you allow" : "Lets agents take screenshots, to know where to click" }
    var symbol: String { self == .accessibility ? "figure.arms.open" : "camera.viewfinder" }
    var settings: URL { URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + (self == .accessibility ? "Accessibility" : "ScreenCapture"))! }
}

struct AppItem: Identifiable, Equatable {
    let id: String
    let name: String
    let icon: NSImage
    static func == (a: Self, b: Self) -> Bool { a.id == b.id }

    init?(id: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        self.id = id
        let title = FileManager.default.displayName(atPath: url.path)
        name = title.hasSuffix(".app") ? String(title.dropLast(4)) : title
        icon = NSWorkspace.shared.icon(forFile: url.path)
    }
}

enum Pause: Equatable {
    case off, forever
    case until(Date, length: TimeInterval)
}

enum Place: String, CaseIterable { case home = "Home", apps = "Apps", settings = "Settings" }

@Observable
final class Model {
    var place = Place.home
    var pause = Pause.off
    var browserOn = true
    var appsOn = true
    var apps: [AppItem] = []
    var granted = Set(Permission.allCases)
    var guiding: Permission?
    var firstStart = false
    var serverUp = true
    var connected = 2
    var working = 1
    var cursor = true
    var agentDisplay = false
    var menuBarIcon = true
    var picking = false
    var search = ""
    var dropping: AppItem?
    var hovered: String?
    /// A Mac on a runner asks for less motion, but the film has to show it.
    var alwaysMove = false
    var openApps: [AppItem] = []
    var otherApps: [AppItem] = []
    var blockedApps: [AppItem] = []
    var allow: (Permission, CGRect) -> Void = { _, _ in }

    var paused: Bool { pause != .off }
    var missing: [Permission] { Permission.allCases.filter { !granted.contains($0) } }
    var needsPermission: Bool { appsOn && !missing.isEmpty }

    var glyph: Brand.Glyph {
        if paused { return .paused }
        if needsPermission || !serverUp { return .attention }
        return .ready
    }

    var headline: String {
        if !serverUp { return "FreeUse isn’t running" }
        switch pause {
        case .forever: return "Agents are paused"
        case .until(let date, _): return "Paused until \(date.formatted(date: .omitted, time: .shortened))"
        case .off: break
        }
        if needsPermission { return "Mac apps need your OK" }
        return browserOn || appsOn ? "Agents can use this Mac" : "Agents can’t use this Mac"
    }

    var detail: String {
        if !serverUp { return "Agents can’t reach this Mac until it runs again." }
        switch pause {
        case .forever: return "They can’t start anything new until you resume."
        case .until: return "Agents can’t start anything new until then."
        case .off: break
        }
        if needsPermission { return "FreeUse has changed, so macOS asks you again. The browser still works." }
        if !browserOn && !appsOn { return "Browser and Mac apps are both off." }
        return activity
    }

    var activity: String {
        switch (connected, working) {
        case (0, _): return "No agent is connected"
        case (_, 0): return "\(connected) connected, none working"
        default: return "\(connected) connected, \(working) working now"
        }
    }

    func pauseFor(minutes: Double?) {
        withAnimation(.smooth(duration: 0.5)) {
            pause = minutes.map { .until(Date().addingTimeInterval($0 * 60), length: $0 * 60) } ?? .forever
        }
    }

    func resume() { withAnimation(.smooth(duration: 0.5)) { pause = .off } }
    func remove(_ app: AppItem) { withAnimation(.snappy) { apps.removeAll { $0 == app } } }
    func add(_ app: AppItem) { withAnimation(.snappy) { if !apps.contains(app) { apps.append(app) }; picking = false; dropping = nil } }
}
