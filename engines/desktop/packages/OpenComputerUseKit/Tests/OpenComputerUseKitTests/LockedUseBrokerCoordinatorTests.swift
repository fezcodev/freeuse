import Foundation
@testable import OpenComputerUseKit
import XCTest

final class LockedUseBrokerCoordinatorTests: XCTestCase {
    private let agent = LockedUseBrokerCoordinator.Context(id: UUID(), role: .agent, userID: 501, auditSessionID: 42)
    private let guardian = LockedUseBrokerCoordinator.Context(id: UUID(), role: .guardian, userID: 501, auditSessionID: 42)
    private let plugin = LockedUseBrokerCoordinator.Context(id: UUID(), role: .plugin, userID: 88, auditSessionID: 42)
    private let locked = LockedUseSession(state: .locked, userID: 501, auditSessionID: 42)
    private let unlocked = LockedUseSession(state: .unlocked, userID: 501, auditSessionID: 42)
    private let healthy = LockedUseStateMachine.Guards(allDisplaysCovered: true, inputTapHealthy: true, watchdogHealthy: true, displayGeneration: 1)

    private func prepare(_ broker: inout LockedUseBrokerCoordinator) throws -> UUID {
        let begin = try broker.handle(.init(operation: .begin, session: locked), context: agent, now: 1)
        let lease = try XCTUnwrap(begin.leaseID)
        XCTAssertEqual(begin.effects, ["prepareGuards"])
        _ = try broker.handle(.init(operation: .guardianHello, leaseID: lease, token: begin.token), context: guardian, now: 1.1)
        let ready = try broker.handle(.init(operation: .guardianReport, leaseID: lease, session: locked, guards: healthy), context: guardian, now: 1.2)
        XCTAssertEqual(ready.effects, ["requestUnlock"])
        return lease
    }

    private func grant(_ broker: inout LockedUseBrokerCoordinator, lease: UUID) throws {
        let claim = try broker.handle(.init(operation: .pluginClaim), context: plugin, now: 1.3)
        let consumed = try broker.handle(.init(operation: .pluginConsume, leaseID: lease, token: claim.token), context: plugin, now: 1.4)
        XCTAssertEqual(consumed.result, .authorized)
        XCTAssertEqual(consumed.phase, .unlocking)
        XCTAssertThrowsError(try broker.handle(.init(operation: .pluginConsume, leaseID: lease, token: claim.token), context: plugin, now: 1.4))
    }

    func testStaleIdleObservationDoesNotPermanentlyDisableLeases() throws {
        var broker = LockedUseBrokerCoordinator(enabled: true, backendValidated: true)
        try broker.suspendForPolicyObservation()
        let begin = try broker.handle(.init(operation: .begin, session: locked), context: agent, now: 1)
        XCTAssertEqual(begin.phase, .preparing)
    }

    func testStaleObservationStopsActionsAndAllowsRecoveryBeforeAnotherLease() throws {
        var broker = LockedUseBrokerCoordinator(enabled: true, backendValidated: true)
        let lease = try prepare(&broker)
        try grant(&broker, lease: lease)
        _ = try broker.handle(.init(operation: .guardianReport, leaseID: lease, session: unlocked, guards: healthy, unlockWorkPending: false), context: guardian, now: 1.5)
        try broker.suspendForPolicyObservation()
        XCTAssertEqual(broker.phase, .relocking)
        XCTAssertThrowsError(try broker.handle(.init(operation: .action, leaseID: lease, session: unlocked), context: agent, now: 1.6))
        _ = try broker.handle(.init(operation: .quiesced, leaseID: lease), context: agent, now: 1.7)
        _ = try broker.handle(.init(operation: .guardianReport, leaseID: lease, session: locked, guards: healthy, unlockWorkPending: false), context: guardian, now: 1.8)
        _ = try broker.handle(.init(operation: .guardianReleased, leaseID: lease), context: guardian, now: 1.9)
        _ = try broker.handle(.init(operation: .status, session: unlocked), context: agent, now: 2)
        XCTAssertNoThrow(try broker.handle(.init(operation: .begin, session: locked), context: agent, now: 2.1))
    }

    func testPermitConsumptionDoesNotAuthorizeGUIUntilObservedUnlock() throws {
        var broker = LockedUseBrokerCoordinator(enabled: true, backendValidated: true)
        let lease = try prepare(&broker)
        try grant(&broker, lease: lease)
        XCTAssertThrowsError(try broker.handle(.init(operation: .action, leaseID: lease, session: unlocked), context: agent, now: 1.5))
        _ = try broker.handle(.init(operation: .guardianReport, leaseID: lease, session: unlocked, guards: healthy, unlockWorkPending: false), context: guardian, now: 1.6)
        let action = try broker.handle(.init(operation: .action, leaseID: lease, session: unlocked), context: agent, now: 1.7)
        XCTAssertEqual(action.result, .active)
        let foreign = LockedUseBrokerCoordinator.Context(id: UUID(), role: .agent, userID: 501, auditSessionID: 42)
        XCTAssertThrowsError(try broker.handle(.init(operation: .action, leaseID: lease, session: unlocked), context: foreign, now: 1.8))
        let status = try broker.handle(.init(operation: .status), context: foreign, now: 1.9)
        XCTAssertNotEqual(status.result, .active)
        XCTAssertNil(status.leaseID)
    }

    func testProtectedReturnRequiresGuardianIdentityInBothProfiles() throws {
        for validation in [false, true] {
            var broker = LockedUseBrokerCoordinator(enabled: true, backendValidated: true, validationMode: validation)
            let begin = try broker.handle(.init(operation: .begin, session: locked), context: agent, now: 1)
            XCTAssertEqual(begin.validationConfirmation, false)
            let hello = try broker.handle(.init(operation: .guardianHello, leaseID: begin.leaseID, token: begin.token), context: guardian, now: 1.1)
            XCTAssertEqual(hello.validationConfirmation, true)
            let status = try broker.handle(.init(operation: .status), context: agent, now: 1.2)
            XCTAssertEqual(status.validationConfirmation, false)
        }
        let old = LockedUseIPCReply(id: UUID(), result: .waiting, phase: .authorizing)
        XCTAssertNil(try JSONDecoder().decode(LockedUseIPCReply.self, from: JSONEncoder().encode(old)).validationConfirmation)
    }

    func testConsumedAllowAndOriginalLockCannotReleaseGuards() throws {
        var broker = LockedUseBrokerCoordinator(enabled: true, backendValidated: true)
        let lease = try prepare(&broker)
        try grant(&broker, lease: lease)
        _ = try broker.handle(.init(operation: .end), context: agent, now: 1.5)
        _ = try broker.handle(.init(operation: .quiesced, leaseID: lease), context: agent, now: 1.6)
        let report = try broker.handle(.init(operation: .guardianReport, leaseID: lease, session: locked, guards: healthy), context: guardian, now: 1.7)
        XCTAssertEqual(report.phase, .relocking)
        XCTAssertFalse(report.effects.contains("releaseGuards"))
    }

    func testLateUnlockIsRelockedBeforeReleaseAfterCancellation() throws {
        var broker = LockedUseBrokerCoordinator(enabled: true, backendValidated: true)
        let lease = try prepare(&broker)
        try grant(&broker, lease: lease)
        _ = try broker.handle(.init(operation: .end), context: agent, now: 1.5)
        _ = try broker.handle(.init(operation: .guardianReport, leaseID: lease, session: unlocked, guards: healthy, unlockWorkPending: false), context: guardian, now: 1.6)
        _ = try broker.handle(.init(operation: .quiesced, leaseID: lease), context: agent, now: 1.7)
        let report = try broker.handle(.init(operation: .guardianReport, leaseID: lease, session: locked, guards: healthy), context: guardian, now: 1.8)
        XCTAssertEqual(report.result, .release)
        XCTAssertTrue(report.effects.contains("releaseGuards"))
    }

    func testRoleSessionChallengeAndStaleEvidenceAreRejected() throws {
        var broker = LockedUseBrokerCoordinator(enabled: true, backendValidated: true)
        let begin = try broker.handle(.init(operation: .begin, session: locked), context: agent, now: 1)
        let lease = try XCTUnwrap(begin.leaseID)
        XCTAssertThrowsError(try broker.handle(.init(operation: .guardianHello, leaseID: lease, token: Data(repeating: 0, count: 32)), context: guardian, now: 1.1))
        XCTAssertThrowsError(try broker.handle(.init(operation: .guardianHello, leaseID: lease, token: begin.token), context: agent, now: 1.1))
        _ = try broker.handle(.init(operation: .guardianHello, leaseID: lease, token: begin.token), context: guardian, now: 1.2)
        _ = try broker.handle(.init(operation: .guardianReport, leaseID: lease, session: locked, guards: healthy), context: guardian, now: 1.3)
        let wrongSession = LockedUseBrokerCoordinator.Context(id: UUID(), role: .plugin, userID: 88, auditSessionID: 43)
        XCTAssertThrowsError(try broker.handle(.init(operation: .pluginClaim), context: wrongSession, now: 1.4))
        XCTAssertThrowsError(try broker.handle(.init(operation: .pluginClaim), context: plugin, now: 2.4))
    }

    func testDisconnectRevokesPendingPermit() throws {
        var broker = LockedUseBrokerCoordinator(enabled: true, backendValidated: true)
        _ = try prepare(&broker)
        try broker.disconnected(agent)
        XCTAssertEqual(broker.phase, .relocking)
        XCTAssertThrowsError(try broker.handle(.init(operation: .pluginClaim), context: plugin, now: 1.4))
    }

    func testNextLeaseWaitsForGuardianReleaseAcknowledgment() throws {
        var broker = LockedUseBrokerCoordinator(enabled: true, backendValidated: true)
        let lease = try prepare(&broker)
        try grant(&broker, lease: lease)
        _ = try broker.handle(.init(operation: .guardianReport, leaseID: lease, session: unlocked, guards: healthy, unlockWorkPending: false), context: guardian, now: 1.5)
        _ = try broker.handle(.init(operation: .end), context: agent, now: 1.6)
        _ = try broker.handle(.init(operation: .guardianReport, leaseID: lease, session: locked,
            guards: healthy, stopReason: .guardLost, unlockWorkPending: false), context: guardian, now: 1.65)
        _ = try broker.handle(.init(operation: .quiesced, leaseID: lease), context: agent, now: 1.7)
        let release = try broker.handle(.init(operation: .guardianReport, leaseID: lease, session: locked,
            guards: healthy, stopReason: .guardLost, unlockWorkPending: false), context: guardian, now: 1.8)
        XCTAssertEqual(release.phase, .idle)
        XCTAssertTrue(release.effects.contains("releaseGuards"))
        let stopped = try broker.handle(.init(operation: .guardianReport, leaseID: lease, session: locked,
            guards: healthy, stopReason: .guardLost, unlockWorkPending: false), context: guardian, now: 1.85)
        XCTAssertEqual(stopped.phase, .idle)
        XCTAssertFalse(broker.isFullyReleased)
        XCTAssertThrowsError(try broker.handle(.init(operation: .begin, session: locked), context: agent, now: 1.9))
        XCTAssertThrowsError(try broker.handle(.init(operation: .guardianReleased, leaseID: lease), context: agent, now: 2))
        _ = try broker.handle(.init(operation: .guardianReleased, leaseID: lease), context: guardian, now: 2.1)
        XCTAssertNoThrow(try broker.handle(.init(operation: .begin, session: locked), context: agent, now: 2.2))
    }

    func testOnlyAdministratorCanFreezeNewLeasesBeforeUninstall() throws {
        var broker = LockedUseBrokerCoordinator(enabled: true, backendValidated: true)
        XCTAssertThrowsError(try broker.handle(.init(operation: .disable), context: agent, now: 1))
        let admin = LockedUseBrokerCoordinator.Context(id: UUID(), role: .observer, userID: 0, auditSessionID: 1)
        let reply = try broker.handle(.init(operation: .disable), context: admin, now: 1.1)
        XCTAssertEqual(reply.result, .ok)
        XCTAssertThrowsError(try broker.handle(.init(operation: .begin, session: locked), context: agent, now: 1.2))
        var active = LockedUseBrokerCoordinator(enabled: true, backendValidated: true)
        _ = try prepare(&active)
        XCTAssertThrowsError(try active.handle(.init(operation: .disable), context: admin, now: 1.3))
        XCTAssertEqual(active.phase, .authorizing)
    }

    func testChangedInstallationRevokesPermitButKeepsDrainageAvailable() throws {
        var broker = LockedUseBrokerCoordinator(enabled: true, backendValidated: true)
        let lease = try prepare(&broker)
        let claim = try broker.handle(.init(operation: .pluginClaim), context: plugin, now: 1.3)
        try broker.invalidateInstallation()
        XCTAssertEqual(broker.phase, .relocking)
        XCTAssertThrowsError(try broker.handle(.init(operation: .pluginConsume, leaseID: lease, token: claim.token), context: plugin, now: 1.4))
        _ = try broker.handle(.init(operation: .guardianReport, leaseID: lease, session: locked, guards: healthy, unlockWorkPending: false), context: guardian, now: 1.5)
        _ = try broker.handle(.init(operation: .quiesced, leaseID: lease), context: agent, now: 1.6)
        _ = try broker.handle(.init(operation: .guardianReport, leaseID: lease, session: locked, guards: healthy, unlockWorkPending: false), context: guardian, now: 1.7)
        _ = try broker.handle(.init(operation: .guardianReleased, leaseID: lease), context: guardian, now: 1.8)
        XCTAssertThrowsError(try broker.handle(.init(operation: .begin, session: locked), context: agent, now: 1.9))
    }

    func testUnvalidatedBackendAndForgedSessionCannotBegin() throws {
        var disabled = LockedUseBrokerCoordinator(enabled: true, backendValidated: false)
        XCTAssertThrowsError(try disabled.handle(.init(operation: .begin, session: locked), context: agent, now: 1))
        var broker = LockedUseBrokerCoordinator(enabled: true, backendValidated: true)
        let wrong = LockedUseSession(state: .locked, userID: 502, auditSessionID: 42)
        XCTAssertThrowsError(try broker.handle(.init(operation: .begin, session: wrong), context: agent, now: 1))
        XCTAssertThrowsError(try broker.handle(.init(operation: .begin, session: locked), context: guardian, now: 1))
    }

    func testUnlockWaitsForTheGateAndClosesItRightAfter() throws {
        var broker = LockedUseBrokerCoordinator(enabled: true, backendValidated: true, requiresGate: true)
        let begin = try broker.handle(.init(operation: .begin, session: locked), context: agent, now: 1)
        let lease = try XCTUnwrap(begin.leaseID)
        _ = try broker.handle(.init(operation: .guardianHello, leaseID: lease, token: begin.token), context: guardian, now: 1.1)
        XCTAssertFalse(broker.wantsGate, "The guards do not shield the screen yet")
        func report(_ now: TimeInterval) throws -> LockedUseIPCReply {
            try broker.handle(.init(operation: .guardianReport, leaseID: lease, session: locked, guards: healthy), context: guardian, now: now)
        }
        XCTAssertFalse(try report(1.2).effects.contains("requestUnlock"))
        XCTAssertTrue(broker.wantsGate)
        XCTAssertThrowsError(try broker.handle(.init(operation: .pluginClaim), context: plugin, now: 1.25))
        broker.observeGate(open: true)
        XCTAssertTrue(try report(1.3).effects.contains("requestUnlock"))
        broker.observeGate(open: true)
        XCTAssertTrue(broker.wantsGate)
        try grant(&broker, lease: lease)
        broker.observeGate(open: true)
        XCTAssertFalse(broker.wantsGate)

        var ended = LockedUseBrokerCoordinator(enabled: true, backendValidated: true, requiresGate: true)
        let second = try ended.handle(.init(operation: .begin, session: locked), context: agent, now: 1)
        _ = try ended.handle(.init(operation: .guardianHello, leaseID: second.leaseID, token: second.token), context: guardian, now: 1.1)
        _ = try ended.handle(.init(operation: .guardianReport, leaseID: second.leaseID, session: locked, guards: healthy), context: guardian, now: 1.2)
        XCTAssertTrue(ended.wantsGate)
        try ended.disconnected(agent)
        ended.observeGate(open: false)
        XCTAssertFalse(ended.wantsGate)
    }

    func testGateRepeatsAFailedWriteAndClosesAfterAnOvertakenWish() {
        final class Rule: @unchecked Sendable { let lock = NSLock(); var fail = 1; var values: [Bool] = [] }
        struct Busy: Error {}
        let rule = Rule()
        let gate = LockedUseGate { open in
            rule.lock.lock(); defer { rule.lock.unlock() }
            if rule.fail > 0 { rule.fail -= 1; throw Busy() }
            rule.values.append(open)
        }
        func settle(open: Bool) { for _ in 0..<20 { gate.set(open: open); Thread.sleep(forTimeInterval: 0.01) } }
        settle(open: true)
        XCTAssertTrue(gate.isOpen)
        settle(open: false)
        XCTAssertFalse(gate.isOpen)
        XCTAssertEqual(rule.values, [true, false])
        gate.set(open: true); gate.set(open: false)
        XCTAssertFalse(gate.isOpen, "Open only counts while it is wanted")
        settle(open: false)
        XCTAssertEqual(rule.values.last, false)
    }

    /// A working lease with both guards, as an agent uses the unlocked screen behind the shields.
    private func active(_ broker: inout LockedUseBrokerCoordinator) throws -> UUID {
        func at(_ context: LockedUseBrokerCoordinator.Context, _ pid: Int32) -> LockedUseBrokerCoordinator.Context {
            .init(id: context.id, role: context.role, userID: context.userID, auditSessionID: context.auditSessionID, processID: pid)
        }
        let begin = try broker.handle(.init(operation: .begin, session: locked), context: at(agent, 10), now: 1)
        let lease = try XCTUnwrap(begin.leaseID)
        let hello = try broker.handle(.init(operation: .guardianHello, leaseID: lease, token: begin.token), context: at(guardian, 11), now: 1.1)
        let watchdog = LockedUseBrokerCoordinator.Context(id: UUID(), role: .guardian, userID: 501, auditSessionID: 42, processID: 12)
        _ = try broker.handle(.init(operation: .watchdogHello, leaseID: lease, token: hello.token), context: watchdog, now: 1.1)
        _ = try broker.handle(.init(operation: .watchdogReport, leaseID: lease, session: locked, guards: healthy), context: watchdog, now: 1.15)
        _ = try broker.handle(.init(operation: .guardianReport, leaseID: lease, session: locked, guards: healthy), context: guardian, now: 1.2)
        try grant(&broker, lease: lease)
        _ = try broker.handle(.init(operation: .guardianReport, leaseID: lease, session: unlocked, guards: healthy, unlockWorkPending: false), context: guardian, now: 1.5)
        XCTAssertEqual(broker.phase, .active)
        return lease
    }

    func testScreenIsLockedByTheServiceWhenBothGuardsDie() throws {
        var broker = LockedUseBrokerCoordinator(enabled: true, backendValidated: true, requiresWatchdog: true)
        let lease = try active(&broker)
        XCTAssertFalse(try broker.observeConsole(unlocked, now: 1.55), "The screen is shielded, so nothing to lock")
        try broker.pollRecordedProcesses { [11, 12].contains($0) }
        XCTAssertEqual(broker.phase, .relocking)
        XCTAssertFalse(try broker.observeConsole(.init(state: .unlocked, userID: 502, auditSessionID: 43), now: 1.6), "Another user's session")
        XCTAssertTrue(try broker.observeConsole(unlocked, now: 1.6))
        _ = try broker.handle(.init(operation: .quiesced, leaseID: lease), context: agent, now: 1.7)
        XCTAssertFalse(try broker.observeConsole(locked, now: 1.8))
        try broker.pollRecordedProcesses { [11, 12].contains($0) }
        XCTAssertEqual(broker.phase, .awaitingManualUnlock)
        XCTAssertTrue(broker.isFullyReleased)
        XCTAssertThrowsError(try broker.handle(.init(operation: .begin, session: locked), context: agent, now: 1.9), "First the user logs in")
        XCTAssertFalse(try broker.observeConsole(locked, now: 2))
        XCTAssertFalse(try broker.observeConsole(unlocked, now: 3))
        XCTAssertEqual(broker.phase, .idle)
        XCTAssertNoThrow(try broker.handle(.init(operation: .begin, session: locked), context: agent, now: 4))
    }

    func testFrozenProcessesAreEndedWhenTheScreenStaysOpen() throws {
        var broker = LockedUseBrokerCoordinator(enabled: true, backendValidated: true, requiresWatchdog: true)
        _ = try active(&broker)
        XCTAssertTrue(broker.overdueProcesses(unlocked, now: 100).isEmpty, "An agent at work is not overdue")
        // The frozen engine keeps the dead main guard in the process list, so only the watchdog seems gone.
        try broker.disconnected(try XCTUnwrap(broker.recordedGuardian))
        try broker.pollRecordedProcesses { $0 == 12 }
        XCTAssertEqual(broker.phase, .relocking)
        XCTAssertFalse(try broker.observeConsole(unlocked, now: 2), "The main guard seems to live")
        XCTAssertTrue(broker.overdueProcesses(unlocked, now: 2).isEmpty)
        XCTAssertTrue(broker.overdueProcesses(unlocked, now: 6.9).isEmpty)
        XCTAssertTrue(broker.overdueProcesses(locked, now: 7).isEmpty, "A locked screen is no reason")
        XCTAssertTrue(broker.overdueProcesses(.init(state: .unlocked, userID: 502, auditSessionID: 43), now: 7).isEmpty)
        XCTAssertEqual(broker.overdueProcesses(unlocked, now: 7).map(\.processID), [10, 11, 12])
        try broker.pollRecordedProcesses { _ in true }
        XCTAssertTrue(try broker.observeConsole(unlocked, now: 7.1))
        XCTAssertFalse(try broker.observeConsole(locked, now: 7.3))
        XCTAssertEqual(broker.phase, .awaitingManualUnlock)
        XCTAssertTrue(broker.overdueProcesses(unlocked, now: 60).isEmpty, "The user has logged in")
        try broker.pollRecordedProcesses { _ in true }
        XCTAssertFalse(try broker.observeConsole(locked, now: 61))
        XCTAssertFalse(try broker.observeConsole(unlocked, now: 62))
        _ = try broker.handle(.init(operation: .begin, session: locked), context: agent, now: 63)
        try broker.disconnected(agent)
        XCTAssertEqual(broker.phase, .relocking)
        XCTAssertTrue(broker.overdueProcesses(unlocked, now: 64).isEmpty, "Each relock has its own 5 s")
    }

    func testDeadWatchdogDoesNotKeepLaterLeasesOut() throws {
        var broker = LockedUseBrokerCoordinator(enabled: true, backendValidated: true, requiresWatchdog: true)
        let lease = try active(&broker)
        try broker.pollRecordedProcesses { $0 == 12 }
        XCTAssertEqual(broker.phase, .relocking)
        XCTAssertFalse(try broker.observeConsole(unlocked, now: 1.6), "The main guard still shields and locks")
        _ = try broker.handle(.init(operation: .quiesced, leaseID: lease), context: agent, now: 1.7)
        _ = try broker.handle(.init(operation: .guardianReport, leaseID: lease, session: locked, guards: healthy, unlockWorkPending: false), context: guardian, now: 1.8)
        _ = try broker.handle(.init(operation: .guardianReleased, leaseID: lease), context: guardian, now: 1.9)
        XCTAssertFalse(broker.isFullyReleased)
        try broker.pollRecordedProcesses { $0 == 12 }
        XCTAssertTrue(broker.isFullyReleased)
    }

    func testUserIsNeitherShutOutByABrokenServiceNorSharesAnAgentsScreen() {
        struct Unreachable: Error {}
        XCTAssertNoThrow(try LockedUseActionScope.requireUsersOwnScreen(phase: { .idle }, guardsRun: { true }))
        XCTAssertNoThrow(try LockedUseActionScope.requireUsersOwnScreen(phase: { throw Unreachable() }, guardsRun: { false }))
        XCTAssertThrowsError(try LockedUseActionScope.requireUsersOwnScreen(phase: { throw Unreachable() }, guardsRun: { true }))
        for phase in [LockedUseStateMachine.Phase.preparing, .authorizing, .unlocking, .active, .relocking] {
            XCTAssertThrowsError(try LockedUseActionScope.requireUsersOwnScreen(phase: { phase }, guardsRun: { false }))
        }
    }

    func testConsoleSessionIsTheOwnersOnly() {
        func user(_ audit: Int, locked: Bool) -> [String: Any] {
            var user: [String: Any] = ["kCGSSessionAuditIDKey": audit, "kCGSSessionUserIDKey": 501,
                "kCGSSessionOnConsoleKey": true, "kCGSessionLoginDoneKey": true]
            if locked { user["CGSSessionScreenIsLocked"] = true }
            return user
        }
        XCTAssertEqual(LockedUseSession.console(users: [user(41, locked: true), user(42, locked: false)], userID: 501, auditSessionID: 42), unlocked)
        XCTAssertEqual(LockedUseSession.console(users: [user(42, locked: true)], userID: 501, auditSessionID: 42), locked)
        XCTAssertEqual(LockedUseSession.console(users: [user(41, locked: false)], userID: 501, auditSessionID: 42).state, .unavailable)
        XCTAssertEqual(LockedUseSession.console(users: [], userID: 501, auditSessionID: 42).state, .unavailable)
    }
}
