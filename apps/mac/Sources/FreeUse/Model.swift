import AppKit
import SwiftUI
import UniformTypeIdentifiers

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

    /// An app that is not installed keeps its place in the list, so that it can be removed.
    init(id: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
            self.init(id: id, name: id, icon: NSWorkspace.shared.icon(for: .applicationBundle))
            return
        }
        self.init(id: id, url: url)
    }

    init(id: String, url: URL) {
        self.init(id: id, name: Self.name(url), icon: NSWorkspace.shared.icon(forFile: url.path))
    }

    private init(id: String, name: String, icon: NSImage) { (self.id, self.name, self.icon) = (id, name, icon) }

    init?(url: URL) {
        guard url.pathExtension == "app", let id = Bundle(url: url)?.bundleIdentifier else { return nil }
        self.init(id: id, url: url)
    }

    nonisolated static func name(_ url: URL) -> String {
        let title = FileManager.default.displayName(atPath: url.path)
        return title.hasSuffix(".app") ? String(title.dropLast(4)) : title
    }
}

enum Pause: Equatable {
    case off, forever
    case until(Date, length: TimeInterval)

    init(_ until: Int64, now: Date) {
        let end = Date(timeIntervalSince1970: Double(until) / 1000), left = end.timeIntervalSince(now)
        // Only the end is stored. For the ring, take the shortest pause on offer that fits.
        self = until == -1 ? .forever : left <= 0 ? .off : .until(end, length: [900, 3600, left].first { $0 >= left - 2 }!)
    }
}

enum Place: String, CaseIterable { case home = "Home", apps = "Apps", settings = "Settings" }

/// One thing a person changes. Whatever gives agents more needs Touch ID or the password; taking away never does.
enum Change: Equatable {
    case pause(minutes: Double?), resume
    case browser(Bool), macApps(Bool), cursor(Bool), agentDisplay(Bool)
    case allow(id: String, name: String), remove(id: String)

    /// macOS shows it as "FreeUse is trying to …".
    var approval: String? {
        switch self {
        case .resume: "let agents use this Mac again"
        case .browser(true): "let agents use tabs in your browser"
        case .macApps(true): "let agents use the Mac apps you allowed"
        case .agentDisplay(true): "let agents move windows to an extra screen"
        // An app can carry any name. Its ID is what gets allowed.
        case .allow(let id, let name): "let agents use \(name) (\(id))"
        default: nil
        }
    }

    /// Nil: nothing to do.
    func patch(for policy: Policy, now: Date = .now) -> [String: Any]? {
        switch self {
        case .pause(let minutes?):
            // A timed pause never shortens a longer one.
            let end = Int64((now.timeIntervalSince1970 + minutes * 60) * 1000)
            return policy.pausedUntil == -1 || policy.pausedUntil >= end ? nil : ["pausedUntil": end]
        case .pause: return ["pausedUntil": -1]
        case .resume: return ["pausedUntil": 0]
        case .browser(let on): return ["tabsPaused": !on]
        case .macApps(let on): return ["appsPaused": !on]
        case .cursor(let on): return ["cursor": on]
        case .agentDisplay(let on): return ["agentDisplay": on]
        case .allow(let id, _): return policy.allow.contains { $0.caseInsensitiveCompare(id) == .orderedSame } ? nil : ["allow": policy.allow + [id]]
        case .remove(let id): return ["allow": policy.allow.filter { $0 != id }]
        }
    }
}

enum Trouble { case notSetUp, settings, helper }

@Observable
final class Model {
    // What the window shows.
    var place = Place.home
    var picking = false
    var search = ""
    var dropping: AppItem?
    var hovered: String?
    var guiding: Permission?
    var note: String?
    var welcoming = false
    /// The first answers are in, so nothing on the first page jumps.
    var ready = false
    private(set) var starting = false

    // What the helper said last.
    private(set) var status: Status?
    private(set) var pause = Pause.off
    private(set) var apps: [AppItem] = []
    private(set) var trouble: Trouble?
    private(set) var granted: Set<Permission> = []
    private(set) var asked: Set<Permission> = []
    private(set) var browserConnected: Bool?
    private(set) var lockedUse: LockedUse?
    /// What the switch shows while macOS asks for the password.
    private(set) var lockedUseWaits: Bool?

    /// The change that waits for Touch ID or the password. Its switch already shows it.
    private(set) var pending: Change?

    var menuBarIcon = UserDefaults.standard.object(forKey: "menuBarIcon") as? Bool ?? true {
        didSet { UserDefaults.standard.set(menuBarIcon, forKey: "menuBarIcon") }
    }

    @ObservationIgnored var visible = false { didSet { if visible && !oldValue { wake() } } }
    @ObservationIgnored var guide: (Permission, CGRect?) -> Void = { _, _ in }
    @ObservationIgnored private let helper: Helping
    @ObservationIgnored private let approver: Approving
    @ObservationIgnored private var saves = 0
    @ObservationIgnored private var restrictions = 0
    @ObservationIgnored private var checking = false
    @ObservationIgnored private var lastCheck = Date.distantPast

    init(helper: Helping, approver: Approving) {
        self.helper = helper
        self.approver = approver
    }

    var policy: Policy? { status?.policy }
    var server: Server? { status?.server }
    var paused: Bool { pause != .off }
    var serverUp: Bool { server?.state == .running || server?.state == .local }
    var connected: Int { server?.connected ?? 0 }
    var working: Int { server?.working ?? 0 }
    var browserName: String { status?.browser == "chrome" ? "Chrome" : "Brave" }
    var hasBrowser: Bool { policy?.tabsOn == true }
    var hasMacApps: Bool { policy?.appsOn == true }

    var browserOn: Bool {
        if case .browser(let on) = pending { return on }
        return hasBrowser && policy?.tabsPaused == false
    }
    var macAppsOn: Bool {
        if case .macApps(let on) = pending { return on }
        return hasMacApps && policy?.appsPaused == false
    }
    var cursor: Bool { policy?.cursor ?? true }
    var agentDisplay: Bool {
        if case .agentDisplay(let on) = pending { return on }
        return policy?.agentDisplay ?? false
    }

    /// Only what macOS answered no to. No answer is not a missing permission.
    var missing: [Permission] { Permission.allCases.filter { asked.contains($0) && !granted.contains($0) } }
    var needsPermission: Bool { hasMacApps && macAppsOn && !missing.isEmpty }

    var glyph: Brand.Glyph {
        if paused { return .paused }
        return trouble != nil || status != nil && (needsPermission || !serverUp) ? .attention : .ready
    }

    var headline: String {
        switch trouble {
        case .notSetUp: return "FreeUse isn’t set up yet"
        case .settings: return "FreeUse can’t read its settings"
        case .helper: return "FreeUse can’t start"
        case nil: break
        }
        guard status != nil else { return "FreeUse" }
        if server?.state == .noAddress { return "Agents can’t reach this Mac" }
        if !serverUp { return "FreeUse isn’t running" }
        switch pause {
        case .forever: return "Agents are paused"
        case .until(let date, _): return "Paused until \(date.formatted(date: .omitted, time: .shortened))"
        case .off: break
        }
        if needsPermission { return "Mac apps need your OK" }
        return browserOn || macAppsOn ? "Agents can use this Mac" : "Agents can’t use this Mac"
    }

    var detail: String {
        switch trouble {
        case .notSetUp: return "Run this once in FreeUse’s folder. It links the app to your settings."
        case .settings: return "Agents are stopped until the file is right again."
        case .helper: return "Its files or Node.js may have moved. Install the app again from FreeUse’s folder."
        case nil: break
        }
        guard status != nil else { return " " }
        if server?.state == .noAddress { return "The network address in its settings isn’t there. Is your VPN on?" }
        if !serverUp { return status?.service == nil ? "No background service runs it." : "Agents can’t reach this Mac until it runs again." }
        switch pause {
        case .forever: return "They can’t start anything new until you resume."
        case .until: return "Agents can’t start anything new until then."
        case .off: break
        }
        if needsPermission { return "macOS asks again when FreeUse’s app engine has changed." + (browserOn ? " The browser still works." : "") }
        if !browserOn && !macAppsOn { return "Browser and Mac apps are both off." }
        return activity
    }

    var activity: String {
        guard server?.state != .local else { return "Agents on this Mac start it when they need it" }
        guard let connected = server?.connected else { return "Running" }
        switch (connected, working) {
        case (0, _): return "No agent is connected"
        case (_, 0): return "\(connected) connected, none working"
        default: return "\(connected) connected, \(working) working now"
        }
    }

    // MARK: Changes

    func change(_ change: Change) {
        note = nil
        guard let reason = change.approval else {
            // It also calls off a wider change that still waits for Touch ID.
            restrictions += 1
            approver.cancel()
            Task { await save(change, since: restrictions) }
            return
        }
        guard pending == nil else { return }
        withAnimation(.snappy) { pending = change }
        let since = restrictions
        Task {
            do {
                try await approver.approve(reason)
                await save(change, since: since)
            } catch ApprovalError.unavailable(let why) {
                note = why
            } catch {}
            withAnimation(.snappy) { pending = nil }
        }
    }

    private func save(_ change: Change, since: Int) async {
        for attempt in 1...4 {
            guard since == restrictions || change.approval == nil, let policy, let patch = change.patch(for: policy) else { return }
            do {
                let saved: Saved = try await helper.ask("save", ["revision": policy.revision, "patch": patch])
                saves += 1
                withAnimation(.smooth(duration: 0.5)) { take(saved.policy) }
                return
            } catch HelperError.refused(let why) where attempt == 4 {
                note = why
            } catch HelperError.refused {
                // The settings changed elsewhere: take them and try again.
                await refresh()
            } catch {
                note = "FreeUse could not save that."
                return
            }
        }
    }

    /// Installs or removes system parts, so macOS itself asks for an administrator's password, both ways.
    func useWhileLocked(_ on: Bool) {
        guard lockedUseWaits == nil else { return }
        note = nil
        withAnimation(.snappy) { lockedUseWaits = on }
        Task {
            do { let _: Done = try await helper.ask("lockedUse", ["on": on]) }
            catch HelperError.refused(let why) { note = why }
            catch { note = "FreeUse could not change that." }
            while checking { try? await Task.sleep(for: .milliseconds(100)) }
            await check()
            withAnimation(.snappy) { lockedUseWaits = nil }
        }
    }

    func start() {
        guard !starting else { return }
        starting = true
        note = nil
        Task {
            do { let _: Done = try await helper.ask("start") }
            catch HelperError.refused(let why) { note = why }
            catch { note = "FreeUse could not start the server." }
            await refresh()
            starting = false
        }
    }

    // MARK: News from the helper

    func live() async {
        while !Task.isCancelled {
            await refresh()
            if guiding != nil || Date.now.timeIntervalSince(lastCheck) > (visible ? 15 : 300) { await check() }
            try? await Task.sleep(for: .seconds(guiding != nil ? 1 : visible ? 2 : 5))
        }
    }

    func wake() {
        Task { await refresh(); await check() }
    }

    func refresh() async {
        let before = saves
        do {
            var news: Status = try await helper.ask("state")
            // An answer from before the last change would show the old settings again.
            if before != saves, let policy { news.policy = policy }
            withAnimation(.smooth(duration: 0.4)) {
                let policy = news.policy
                if status != news { status = news }
                take(policy)
                trouble = nil
            }
        } catch {
            withAnimation { trouble = switch error as? HelperError { case .notSetUp: .notSetUp; case .refused: .settings; default: .helper } }
        }
    }

    private func take(_ policy: Policy) {
        if status?.policy != policy { status?.policy = policy }
        if apps.map(\.id) != policy.allow { apps = policy.allow.map(AppItem.init(id:)) }
        let now = Pause(policy.pausedUntil, now: .now)
        if pause != now {
            pause = now
            AccessibilityNotification.Announcement(headline).post()
        }
    }

    func check() async {
        guard !checking, status != nil else { return }
        checking = true
        defer { checking = false }
        guard let news: Checks = try? await helper.ask("checks") else { return }
        lastCheck = .now
        let answers: [Permission: Bool] = ([.accessibility: news.accessibility, .screenshots: news.screenshots] as [Permission: Bool?]).compactMapValues { $0 }
        withAnimation(.smooth(duration: 0.4)) {
            asked = Set(answers.keys)
            granted = Set(answers.filter(\.value).keys)
            browserConnected = news.browser
            lockedUse = news.lockedUse
        }
    }

    // MARK: Permissions

    func allow(_ permission: Permission, from frame: CGRect? = nil) {
        withAnimation { guiding = permission }
        guide(permission, frame)
    }

    /// Clears an outdated entry in System Settings, and lets the engine ask macOS where that is needed.
    func prepare(_ permission: Permission, ask: Bool) async {
        let _: Done? = try? await helper.ask("prepare", ["permission": permission.rawValue, "ask": ask])
    }

    // MARK: Apps

    func isBlocked(_ id: String) -> Bool { status?.blocked.contains(id.lowercased()) == true }
    func isAllowed(_ id: String) -> Bool { policy?.allow.contains { $0.caseInsensitiveCompare(id) == .orderedSame } == true }

    func allow(_ app: AppItem) {
        if isBlocked(app.id) { note = "Agents can never use \(app.name)." }
        else if app.id.range(of: #"^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$"#, options: .regularExpression) == nil { note = "\(app.name) has no name that FreeUse can check." }
        else { change(.allow(id: app.id, name: app.name)) }
    }
}
