import XCTest
@testable import FreeUse

/// Answers like the Node helper, from memory.
@MainActor
private final class FakeHelper: Helping {
    var status: Status
    var checks = Checks(accessibility: true, screenshots: true, browser: true)
    var saved: [[String: Any]] = []
    var beforeSave: () async -> Void = {}
    var error: HelperError?
    var switched: [Bool] = []
    var refusal: HelperError?

    init(_ change: (inout Policy) -> Void = { _ in }) {
        var policy = Policy(revision: "0", appsOn: true, tabsOn: true, pausedUntil: 0, appsPaused: false, tabsPaused: false, allow: ["com.example.One"], cursor: true, agentDisplay: false)
        change(&policy)
        status = Status(policy: policy, server: Server(state: .running, version: "1", connected: 2, working: 0), browser: "brave", blocked: ["com.apple.terminal"], service: "x", log: nil, engine: nil)
    }

    func ask<T: Decodable>(_ name: String, _ details: [String: Any]) async throws -> T {
        if let error { throw error }
        switch name {
        case "state": return status as! T
        case "checks": return checks as! T
        case "save":
            let action = beforeSave
            beforeSave = {}
            await action()
            guard details["revision"] as? String == status.policy.revision else { throw HelperError.refused("Settings changed elsewhere.") }
            let patch = details["patch"] as! [String: Any]
            saved.append(patch)
            edit {
                if let until = patch["pausedUntil"] as? Int64 ?? (patch["pausedUntil"] as? Int).map(Int64.init) { $0.pausedUntil = until }
                if let ids = patch["allow"] as? [String] { $0.allow = ids }
                if let off = patch["tabsPaused"] as? Bool { $0.tabsPaused = off }
            }
            return Saved(policy: status.policy) as! T
        case "lockedUse":
            switched.append(details["on"] as! Bool)
            if let refusal { throw refusal }
            checks.lockedUse?.on = switched.last!
            return Done() as! T
        default: return Done() as! T
        }
    }

    func edit(_ change: (inout Policy) -> Void) {
        change(&status.policy)
        status.policy.revision = String(Int(status.policy.revision)! + 1)
    }
}

@MainActor
private final class FakeApproval: Approving {
    var reasons: [String] = []
    private var waiting: CheckedContinuation<Void, Error>?
    func approve(_ reason: String) async throws {
        reasons.append(reason)
        try await withCheckedThrowingContinuation { waiting = $0 }
    }
    func cancel() { waiting?.resume(throwing: ApprovalError.cancelled); waiting = nil }
    func accept() { waiting?.resume(); waiting = nil }
}

@MainActor
final class ModelTests: XCTestCase {
    private func make(_ change: (inout Policy) -> Void = { _ in }) async -> (Model, FakeHelper, FakeApproval) {
        let helper = FakeHelper(change), approval = FakeApproval()
        let model = Model(helper: helper, approver: approval)
        await model.refresh()
        await model.check()
        return (model, helper, approval)
    }

    private func settle(_ done: () -> Bool = { false }) async {
        for _ in 0..<200 where !done() { try? await Task.sleep(for: .milliseconds(1)) }
    }

    func testOnlyMoreAccessAsksForApproval() {
        let more: [Change] = [.resume, .browser(true), .macApps(true), .agentDisplay(true), .allow(id: "a.b", name: "B")]
        let less: [Change] = [.pause(minutes: 15), .pause(minutes: nil), .browser(false), .macApps(false), .agentDisplay(false), .remove(id: "a.b"), .cursor(true), .cursor(false)]
        for change in more { XCTAssertNotNil(change.approval, "\(change)") }
        for change in less { XCTAssertNil(change.approval, "\(change)") }
        XCTAssertEqual(Change.allow(id: "a.b", name: "Notes").approval, "let agents use Notes (a.b)")
    }

    func testATimedPauseNeverShortensAnother() async {
        let (model, _, _) = await make()
        var policy = model.policy!
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(Change.pause(minutes: 15).patch(for: policy, now: now)?["pausedUntil"] as? Int64, 1_000_900_000)
        for long in [-1, 1_003_600_000] as [Int64] {
            policy.pausedUntil = long
            XCTAssertNil(Change.pause(minutes: 15).patch(for: policy, now: now))
            XCTAssertEqual(Change.pause(minutes: nil).patch(for: policy, now: now)?["pausedUntil"] as? Int, -1)
        }
    }

    func testPauseIsReadFromItsEnd() {
        let now = Date(timeIntervalSince1970: 1000)
        XCTAssertEqual(Pause(0, now: now), .off)
        XCTAssertEqual(Pause(-1, now: now), .forever)
        XCTAssertEqual(Pause(1_000_000, now: now), .off)
        XCTAssertEqual(Pause(1_600_000, now: now), .until(Date(timeIntervalSince1970: 1600), length: 900))
        XCTAssertEqual(Pause(1_901_000, now: now), .until(Date(timeIntervalSince1970: 1901), length: 900))
        XCTAssertEqual(Pause(3_000_000, now: now), .until(Date(timeIntervalSince1970: 3000), length: 3600))
        XCTAssertEqual(Pause(9_000_000, now: now), .until(Date(timeIntervalSince1970: 9000), length: 8000))
    }

    func testPauseSavesAtOnceAlsoWhenTheSettingsJustChanged() async {
        let (model, helper, approval) = await make()
        helper.edit { $0.allow = ["com.example.Two"] }
        model.change(.pause(minutes: nil))
        await settle { model.paused }
        XCTAssertEqual(model.pause, .forever)
        XCTAssertEqual(helper.status.policy.allow, ["com.example.Two"])
        XCTAssertEqual(approval.reasons, [])
        XCTAssertNil(model.note)
    }

    func testResumeWaitsForApproval() async {
        let (model, helper, approval) = await make { $0.pausedUntil = -1 }
        model.change(.resume)
        await settle()
        XCTAssertTrue(model.paused && helper.saved.isEmpty && model.pending == .resume)
        approval.accept()
        await settle { !model.paused }
        XCTAssertEqual(model.pause, .off)
        XCTAssertEqual(approval.reasons, ["let agents use this Mac again"])
    }

    func testPauseWinsOverAnythingThatStillWaits() async {
        let (model, helper, approval) = await make { $0.tabsPaused = true }
        model.change(.browser(true))
        await settle()
        XCTAssertTrue(model.browserOn, "the switch shows what is being approved")
        model.change(.pause(minutes: nil))
        approval.accept()
        await settle { model.paused && model.pending == nil }
        XCTAssertFalse(model.browserOn)
        XCTAssertTrue(helper.status.policy.tabsPaused)
        XCTAssertEqual(helper.saved.count, 1)
    }

    func testPauseWinsOverAResumeThatIsAlreadyOnItsWay() async {
        let (model, helper, approval) = await make { $0.pausedUntil = -1 }
        model.change(.resume)
        await settle()
        helper.beforeSave = {
            model.change(.pause(minutes: nil))
            await self.settle { helper.saved.count == 1 }
            helper.edit { _ in }
        }
        approval.accept()
        await settle { model.pending == nil }
        XCTAssertEqual(helper.status.policy.pausedUntil, -1)
        XCTAssertTrue(model.paused)
    }

    func testUsingALockedMacIsWhatWasReallyInstalled() async {
        let (model, helper, approval) = await make()
        XCTAssertNil(model.lockedUse, "this build can’t")
        helper.checks.lockedUse = LockedUse(on: false, works: false, outdated: false, missing: [])
        await model.check()
        helper.refusal = .refused("Not done")
        model.useWhileLocked(true)
        XCTAssertEqual(model.lockedUseWaits, true)
        model.useWhileLocked(false)
        await settle { model.lockedUseWaits == nil }
        XCTAssertEqual(helper.switched, [true], "one at a time")
        XCTAssertEqual(model.lockedUse?.on, false)
        XCTAssertEqual(model.note, "Not done")
        helper.refusal = nil
        model.useWhileLocked(true)
        await settle { model.lockedUseWaits == nil }
        XCTAssertEqual(model.lockedUse?.on, true)
        XCTAssertNil(model.note)
        XCTAssertEqual(approval.reasons, [], "macOS asks for the password itself")
    }

    func testAppsThatCanNeverBeAllowedAreNotEvenAsked() async {
        let (model, _, approval) = await make()
        model.allow(AppItem(id: "com.apple.Terminal"))
        await settle()
        XCTAssertEqual(approval.reasons, [])
        XCTAssertNotNil(model.note)
        model.allow(AppItem(id: "COM.EXAMPLE.ONE"))
        await settle()
        approval.accept()
        await settle { model.pending == nil }
        XCTAssertEqual(model.apps.map(\.id), ["com.example.One"], "the same app is not added twice")
    }

    func testRemovingKeepsAppsThatWereAddedElsewhere() async {
        let (model, helper, _) = await make()
        helper.edit { $0.allow = ["com.example.One", "com.example.Two"] }
        model.change(.remove(id: "com.example.One"))
        await settle { model.apps.map(\.id) == ["com.example.Two"] }
        XCTAssertEqual(helper.status.policy.allow, ["com.example.Two"])
    }

    func testStatesThatNeedAttention() async {
        let (model, helper, _) = await make()
        XCTAssertEqual(model.glyph, .ready)
        XCTAssertEqual(model.headline, "Agents can use this Mac")
        helper.checks = Checks(accessibility: nil, screenshots: nil, browser: false)
        await model.check()
        XCTAssertFalse(model.needsPermission, "no answer is not a no")
        helper.checks = Checks(accessibility: false, screenshots: true, browser: true)
        await model.check()
        XCTAssertEqual(model.missing, [.accessibility])
        XCTAssertEqual(model.glyph, .attention)
        helper.edit { $0.pausedUntil = -1 }
        await model.refresh()
        XCTAssertEqual(model.glyph, .paused)
        helper.status.server = Server(state: .stopped)
        await model.refresh()
        XCTAssertEqual(model.headline, "FreeUse isn’t running")
        for (error, trouble) in [(HelperError.notSetUp, Trouble.notSetUp), (.refused("x"), .settings), (.gone, .helper)] {
            helper.error = error
            await model.refresh()
            XCTAssertEqual(model.trouble, trouble)
        }
    }

    func testThePanelStaysUnderSystemSettingsAndOnTheScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1600, height: 960), size = CGSize(width: 460, height: 110)
        let free = Guide.place(size, under: CGRect(x: 400, y: 300, width: 720, height: 600), on: [screen])
        XCTAssertEqual(free.y, 198)
        XCTAssertTrue(free.x >= 614 && free.x + size.width <= 1120)
        XCTAssertEqual(Guide.place(size, under: CGRect(x: 400, y: 20, width: 720, height: 600), on: [screen]).y, 12)
        let second = CGRect(x: 1600, y: 0, width: 1000, height: 800)
        XCTAssertTrue(second.contains(Guide.place(size, under: CGRect(x: 2100, y: 100, width: 720, height: 600), on: [screen, second])))
    }

    func testTheMenuOffersOnlyWhatFits() async {
        let (model, helper, _) = await make { $0.allow = [] }
        let status = StatusMenu(model: model) { _ in }
        func titles() -> [String] { let menu = NSMenu(); status.fill(menu, front: nil); return menu.items.dropFirst().map(\.title).filter { !$0.isEmpty } }
        XCTAssertEqual(titles(), ["Pause Agents", "For 15 Minutes", "For 1 Hour", "Until I Resume", "Agents Can Use", "Browser", "Mac Apps", "Open FreeUse", "Quit FreeUse"])
        helper.edit { $0.pausedUntil = -1 }
        await model.refresh()
        XCTAssertEqual(Array(titles().prefix(2)), ["Resume…", "When You Resume"])
        helper.error = .gone
        await model.refresh()
        XCTAssertEqual(titles(), ["Open FreeUse", "Quit FreeUse"])
    }
}
