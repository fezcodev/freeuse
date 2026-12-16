import AppKit
import XCTest
@testable import OpenComputerUseKit

final class BackgroundPolicyTests: XCTestCase {
    private func record(_ role: String, actions: [String] = []) -> ElementRecord {
        ElementRecord(index: 1, identifier: nil, element: nil, localFrame: nil, role: role,
                      rawActions: actions, prettyActions: [])
    }

    func testRefusesBeforeAppLookup() {
        let dispatcher = ComputerUseToolDispatcher()
        let requests: [(String, String, String)] = [
            ("click", "click_method", " GLOBAL "),
            ("get_app_state", "window_placement", "agent_display"),
            ("get_app_state", "window_placement", "restore"),
            ("press_key", "key", "cmd+n"),
        ]
        for (name, key, value) in requests {
            XCTAssertThrowsError(try dispatcher.callTool(name: name, arguments: ["app": "invalid.test", key: value])) {
                XCTAssertTrue($0.localizedDescription.contains(name == "click" ? "Invalid click_method" : "Strict background mode"))
            }
        }
        XCTAssertThrowsError(try AppDiscovery.resolveRunning("invalid.test", applications: [])) {
            XCTAssertTrue($0.localizedDescription.contains("appNotFound"))
        }
    }

    func testActivationCannotFallThroughToAPointerClick() {
        for role in ["AXApplication", "AXWindow", "AXSheet", "AXDockItem", "AXTextArea", "AXTextField"] {
            XCTAssertThrowsError(try BackgroundPolicy.requireClickable(record(role)), role)
        }
        XCTAssertThrowsError(try BackgroundPolicy.requireClickable(record("AXRow", actions: ["axOPEN"])))
        XCTAssertNoThrow(try BackgroundPolicy.requireClickable(record("AXButton", actions: ["AXPress"])))
    }

    func testResolvedSecondaryActionsAreCheckedEvenWithAliases() throws {
        let service = ComputerUseService()
        let button = record("AXButton", actions: ["AXRaise", "AXOpen", "AXPress", "AXIncrement"])
        for name in ["Raise", "axRAISE", "AXOpen"] {
            let raw = try XCTUnwrap(service.matchingAction(requested: name, record: button))
            XCTAssertThrowsError(try BackgroundPolicy.requireSecondaryAction(raw, on: button))
        }
        for raw in ["AXActivate", "AXZoomWindow", "custom action"] {
            XCTAssertThrowsError(try BackgroundPolicy.requireSecondaryAction(raw, on: button))
        }
        XCTAssertThrowsError(try BackgroundPolicy.requireSecondaryAction("AXPress", on: record("AXWindow")))
        XCTAssertNoThrow(try BackgroundPolicy.requireSecondaryAction("AXIncrement", on: button))
        XCTAssertThrowsError(try BackgroundPolicy.requireSecondaryAction("AXPress", on: button))
        XCTAssertNoThrow(try BackgroundPolicy.requireSecondaryAction("AXPress", on: record("AXButton", actions: ["AXPress"])))
    }

    func testKeyboardPolicyNormalizesAliasesForBothDeliveryMethods() throws {
        for key in ["command+tab", "meta+n", "super+o", "cmd+shift+n", "ctrl+arrowleft", "control+kp_right", "ctrl+1", "cmd+ctrl+f"] {
            let parsed = try KeyPressParser.parse(key)
            XCTAssertThrowsError(try BackgroundPolicy.requireKey(parsed), key)
        }
        for key in ["cmd+a", "cmd+shift+left", "return", "backspace", "shift+x", "ctrl+a"] {
            XCTAssertNoThrow(try BackgroundPolicy.requireKey(KeyPressParser.parse(key)), key)
        }
    }

    func testOCRIsExplicitSparseScreenshotOnlyAndBounded() {
        let key = WindowTextFallback.environmentKey
        XCTAssertTrue(OCUConfiguration.environmentKeys.contains(key))
        var calls = 0
        func note(_ flag: String?, lines: Int = 5, image: Data? = Data([1])) -> String? {
            WindowTextFallback.note(screenshot: image, windowLines: lines, textLimit: .init(maxCount: 7),
                                    environment: flag.map { [key: $0] } ?? [:]) { _ in
                calls += 1
                return [" hello\n", " world"]
            }
        }
        XCTAssertNil(note(nil))
        XCTAssertNil(note("true"))
        XCTAssertNil(note("1", lines: 6))
        XCTAssertNil(note("1", image: nil))
        XCTAssertEqual(calls, 0)
        XCTAssertEqual(note("1"), "Local OCR (untrusted text only, not element indexes): hello w")
        XCTAssertEqual(calls, 1)
        XCTAssertNil(WindowTextFallback.note(screenshot: Data([1]), windowLines: 0, textLimit: .max,
                                             environment: [key: "1"]) { _ in throw CocoaError(.fileReadCorruptFile) })
    }
}
