import AppKit
import XCTest
@testable import OpenComputerUseKit

final class ScrollEventTests: XCTestCase {
    func testScrollSchemaAllowsOmittedElementIndexAndSupportsCoordinates() throws {
        let tools = Dictionary(uniqueKeysWithValues: ToolDefinitions.all.map { ($0.name, $0) })
        let scroll = try XCTUnwrap(tools["scroll"])
        let required = scroll.inputSchema["required"] as? [String] ?? []
        XCTAssertEqual(Set(required), Set(["app", "direction"]))
        XCTAssertFalse(required.contains("element_index"))

        let props = scroll.inputSchema["properties"] as? [String: [String: Any]] ?? [:]
        XCTAssertNotNil(props["x"])
        XCTAssertNotNil(props["y"])
        XCTAssertNotNil(props["element_index"])
        XCTAssertNil(props["scroll_mode"])
    }

    func testScrollRejectsHalfCoordinatePairAndMutuallyExclusiveArguments() {
        let dispatcher = ComputerUseToolDispatcher()
        let half = dispatcher.callToolAsResult(
            name: "scroll",
            arguments: ["app": "Finder", "direction": "down", "x": 100]
        )
        XCTAssertTrue(half.isError)
        XCTAssertTrue(half.primaryText?.contains("both x and y") == true)

        let both = dispatcher.callToolAsResult(
            name: "scroll",
            arguments: ["app": "Finder", "direction": "down", "element_index": "1", "x": 100, "y": 200]
        )
        XCTAssertTrue(both.isError)
        XCTAssertTrue(both.primaryText?.contains("not both") == true)
    }

    func testEachPageGetsItsOwnLineEvent() throws {
        func lines(_ pages: Double) throws -> [Int64] {
            try InputSimulation.makeScrollEvents(at: .zero, direction: "up", pages: pages).map { $0.getIntegerValueField(.scrollWheelEventDeltaAxis1) }
        }
        XCTAssertEqual(try lines(0.5), [6])
        XCTAssertEqual(try lines(3), [12, 12, 12])
        XCTAssertEqual(try lines(1e9).count, 10)
    }

    func testScrollEventNamesItsWindow() throws {
        try XCTSkipUnless(SkyLightSPI.shared.canAddressWindows)
        for event in try InputSimulation.makeScrollEvents(at: CGPoint(x: 300, y: 400), direction: "down", pages: 1) {
            try SkyLightSPI.shared.address(event, toWindow: 4242, at: CGPoint(x: 30, y: 40))
            XCTAssertEqual(NSEvent(cgEvent: event)?.windowNumber, 4242)
            XCTAssertEqual(event.location, CGPoint(x: 300, y: 400))
        }
    }

    func testScrollPointOfATallElementStaysInsideTheWindow() {
        let window = CGSize(width: 600, height: 400)
        XCTAssertEqual(visibleScrollPoint(of: CGRect(x: 100, y: 100, width: 200, height: 100), windowSize: window), CGPoint(x: 200, y: 150))
        XCTAssertEqual(visibleScrollPoint(of: CGRect(x: 0, y: 100, width: 600, height: 12000), windowSize: window), CGPoint(x: 300, y: 250))
        XCTAssertNil(visibleScrollPoint(of: CGRect(x: 0, y: 900, width: 600, height: 100), windowSize: window))
    }
}
