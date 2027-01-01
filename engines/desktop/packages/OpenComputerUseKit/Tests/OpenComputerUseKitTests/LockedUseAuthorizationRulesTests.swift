import Foundation
@testable import OpenComputerUseKit
import XCTest

final class LockedUseAuthorizationRulesTests: XCTestCase {
    private func data(_ object: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: object, format: .xml, options: 0)
    }
    private func object(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any])
    }

    func testPlugInIsAskedOnlyBehindAClosedGate() throws {
        let rights = Dictionary(uniqueKeysWithValues: LockedUseAuthorizationRules.ownRights.map { ($0.name, $0.rule) })
        XCTAssertEqual(rights[LockedUseAuthorizationRules.gateRight]?["class"] as? String, "deny")
        let entry = try XCTUnwrap(rights[LockedUseAuthorizationRules.remoteRight])
        XCTAssertEqual(entry["rule"] as? [String], [LockedUseAuthorizationRules.gateRight, LockedUseAuthorizationRules.mechanismRight])
        XCTAssertEqual(entry["k-of-n"] as? Int, 2, "Both must agree")
        for (name, rule) in rights {
            XCTAssertTrue(LockedUseAuthorizationRules.isOwn(rule, name: name))
            XCTAssertFalse(LockedUseAuthorizationRules.isOwn(["class": "user"], name: name))
        }
        var changed = entry; changed["k-of-n"] = 1
        XCTAssertFalse(LockedUseAuthorizationRules.isOwn(changed, name: LockedUseAuthorizationRules.remoteRight))
        changed = entry; changed["rule"] = [LockedUseAuthorizationRules.mechanismRight]
        XCTAssertFalse(LockedUseAuthorizationRules.isOwn(changed, name: LockedUseAuthorizationRules.remoteRight))
        changed = try XCTUnwrap(rights[LockedUseAuthorizationRules.mechanismRight])
        changed["mechanisms"] = [LockedUseAuthorizationRules.remoteMechanism, "other:allow"]
        XCTAssertFalse(LockedUseAuthorizationRules.isOwn(changed, name: LockedUseAuthorizationRules.mechanismRight))
        changed["mechanisms"] = [LockedUseAuthorizationRules.remoteMechanism]; changed["shared"] = true
        XCTAssertFalse(LockedUseAuthorizationRules.isOwn(changed, name: LockedUseAuthorizationRules.mechanismRight))
    }

    func testDefaultFallbackAndUnrelatedFieldsSurviveRoundTrip() throws {
        let before = try data(["class": "rule", "rule": ["use-login-window-ui"], "version": 1,
            "comment": "existing comment", "shared": false, "created": 10.5, "modified": 20.5])
        let plan = try LockedUseAuthorizationRules.planInstallation(current: before)
        let installed = try object(plan.installed)
        XCTAssertEqual(installed["rule"] as? [String], [LockedUseAuthorizationRules.remoteRight, "use-login-window-ui"])
        XCTAssertEqual(installed["comment"] as? String, "existing comment")
        XCTAssertEqual(installed["shared"] as? Bool, false)
        XCTAssertTrue(try LockedUseAuthorizationRules.installationStillApplicable(current: before, plan: plan))
        XCTAssertTrue(try LockedUseAuthorizationRules.installationObserved(current: plan.installed, plan: plan))
        let restored = try object(LockedUseAuthorizationRules.planUninstallation(current: plan.installed, plan: plan))
        XCTAssertEqual(restored["rule"] as? [String], ["use-login-window-ui"])
        XCTAssertNil(restored["k-of-n"])
    }

    func testPlatformSSOAndExistingOrderArePreserved() throws {
        let before = try data(["class": "rule", "k-of-n": 1, "rule": ["psso-screensaver", "enterprise-fallback"]])
        let plan = try LockedUseAuthorizationRules.planInstallation(current: before)
        XCTAssertEqual(try object(plan.installed)["rule"] as? [String],
            [LockedUseAuthorizationRules.remoteRight, "psso-screensaver", "enterprise-fallback"])
    }

    func testRemovalKeepsWhatAnotherProgramChanged() throws {
        let before = try data(["class": "rule", "rule": ["use-login-window-ui"]])
        let plan = try LockedUseAuthorizationRules.planInstallation(current: before)
        var changed = try object(plan.installed)
        changed["rule"] = [LockedUseAuthorizationRules.remoteRight, "psso-screensaver"]
        let left = try object(LockedUseAuthorizationRules.planUninstallation(current: data(changed), plan: plan))
        XCTAssertEqual(left["rule"] as? [String], ["psso-screensaver"])
        changed["rule"] = ["psso-screensaver"]
        XCTAssertEqual(try object(LockedUseAuthorizationRules.planUninstallation(current: data(changed), plan: plan))["rule"] as? [String], ["psso-screensaver"])
        changed["rule"] = [LockedUseAuthorizationRules.remoteRight]
        XCTAssertEqual(try object(LockedUseAuthorizationRules.planUninstallation(current: data(changed), plan: plan))["rule"] as? [String], ["use-login-window-ui"])
        changed["rule"] = [LockedUseAuthorizationRules.remoteRight, "psso-screensaver"]
        XCTAssertFalse(try LockedUseAuthorizationRules.installationStillApplicable(current: data(changed), plan: plan))
    }

    func testMalformedOrDifferentThresholdNeverWeakensPolicy() throws {
        let inputs: [[String: Any]] = [
            ["class": "user", "rule": ["use-login-window-ui"]],
            ["class": "rule", "rule": ["a", "b"], "k-of-n": 2],
            ["class": "rule", "rule": ["a"], "k-of-n": true],
            ["class": "rule", "rule": []],
            ["class": "rule", "rule": ["a", "a"]],
            ["class": "rule", "rule": [""]],
            ["class": "rule", "rule": ["a"], "k-of-n": "1"],
        ]
        for input in inputs { XCTAssertThrowsError(try LockedUseAuthorizationRules.planInstallation(current: data(input))) }
        XCTAssertThrowsError(try LockedUseAuthorizationRules.planInstallation(current: Data()))
    }

    func testOwnReferenceIsNeverDuplicatedOrSilentlyClaimed() throws {
        let current = try data(["class": "rule", "rule": [LockedUseAuthorizationRules.remoteRight, "use-login-window-ui"]])
        XCTAssertThrowsError(try LockedUseAuthorizationRules.planInstallation(current: current))
    }

    func testTamperedPersistedPlanIsRejected() throws {
        let before = try data(["class": "rule", "rule": ["use-login-window-ui"]])
        let plan = try LockedUseAuthorizationRules.planInstallation(current: before)
        let encoded = try JSONEncoder().encode(plan)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        json["installed"] = try data(["class": "rule", "rule": ["allow"]]).base64EncodedString()
        let changed = try JSONDecoder().decode(LockedUseAuthorizationRules.Plan.self,
            from: JSONSerialization.data(withJSONObject: json))
        XCTAssertThrowsError(try LockedUseAuthorizationRules.planUninstallation(current: plan.installed, plan: changed))
    }

    func testAuthDatabaseTimestampsDoNotInvalidateSemanticComparison() throws {
        let before = try data(["class": "rule", "rule": ["use-login-window-ui"]])
        let plan = try LockedUseAuthorizationRules.planInstallation(current: before)
        var observed = try object(plan.installed)
        observed["created"] = 10.5
        observed["modified"] = 999.5
        XCTAssertTrue(try LockedUseAuthorizationRules.installationObserved(current: data(observed), plan: plan))
        XCTAssertNoThrow(try LockedUseAuthorizationRules.planUninstallation(current: data(observed), plan: plan))
    }
}
