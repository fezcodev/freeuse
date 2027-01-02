import CoreGraphics
import XCTest
@testable import OpenComputerUseKit

final class ScrollMovementTests: XCTestCase {
    func testAScrollThatMovesNothingIsNotReportedAsASuccess() {
        var slept: TimeInterval = 0
        let still = ScrollMovement.observe(positions: { [CGPoint(x: 1, y: 2), nil] }, includesContent: true, sleep: { slept += $0 }, scroll: {})
        XCTAssertEqual(still, .still)
        XCTAssertEqual(slept, 0.6, accuracy: 0.11)
        XCTAssertTrue(still.note(windowMayBeStopped: false)?.contains("nothing moved") == true)
        XCTAssertTrue(still.note(windowMayBeStopped: true)?.contains("covered") == true)
        XCTAssertFalse(still.note(windowMayBeStopped: true)?.contains("Bring") == true)
        XCTAssertNil(ScrollMovement.moved.note(windowMayBeStopped: true))
    }

    func testALateMoveIsFound() {
        var y: CGFloat = 100, slept = 0
        XCTAssertEqual(ScrollMovement.observe(positions: { [CGPoint(x: 0, y: y)] }, includesContent: true, sleep: { _ in slept += 1; if slept == 3 { y = 40 } }, scroll: {}), .moved)
        XCTAssertEqual(slept, 3)
    }

    func testARowThatIsGoneCountsAsMovedAndNothingToCompareIsUnknown() {
        XCTAssertEqual(ScrollMovement.compare(before: [.zero], after: [nil]), .moved)
        XCTAssertEqual(ScrollMovement.compare(before: [nil], after: [.zero]), .unknown)
        XCTAssertEqual(ScrollMovement.compare(before: [], after: []), .unknown)
        XCTAssertNotNil(ScrollMovement.unknown.note(windowMayBeStopped: false))
    }

    func testSamplesComeFromAroundTheScrollPoint() {
        let window = CGRect(x: 0, y: 0, width: 1000, height: 1000)
        let sidebar = (0..<20).map { CGRect(x: 0, y: $0 * 20, width: 100, height: 20) }
        let rows = (0..<20).map { CGRect(x: 400, y: $0 * 50, width: 500, height: 50) }
        let picked = ScrollMovement.sampleIndexes(frames: [window] + sidebar + rows, around: CGPoint(x: 650, y: 510))
        XCTAssertEqual(picked.count, ScrollMovement.sampleLimit)
        XCTAssertEqual(picked.first, 31)
        XCTAssertTrue(picked.allSatisfy { $0 == 0 || $0 > 20 })
    }

    func testContentThatAnAppDrawsItselfCannotBeChecked() {
        let window = CGRect(x: 0, y: 0, width: 800, height: 600), close = CGRect(x: 7, y: 6, width: 14, height: 16)
        let point = CGPoint(x: 400, y: 300)
        func content(_ frames: [CGRect], in target: CGRect? = nil) -> Bool { ScrollMovement.includesContent(frames: frames, at: point, in: target, windowSize: window.size) }
        XCTAssertFalse(content([window, CGRect(x: 0, y: 28, width: 800, height: 572), close]))
        XCTAssertTrue(content([window, CGRect(x: 200, y: 280, width: 600, height: 40)]))
        XCTAssertTrue(content([window, CGRect(x: 0, y: -900, width: 800, height: 5000)]))
        let pane = CGRect(x: 320, y: 150, width: 180, height: 400)
        XCTAssertFalse(content([window, pane]))
        XCTAssertFalse(content([window, pane], in: pane))
        XCTAssertTrue(content([window, pane, CGRect(x: 320, y: 290, width: 180, height: 20)], in: pane))

        let drawn = ScrollMovement.observe(positions: { [.zero] }, includesContent: false, sleep: { _ in }, scroll: {})
        XCTAssertEqual(drawn, .unknown)
        XCTAssertTrue(drawn.note(windowMayBeStopped: false)?.contains("could not check") == true)
    }
}
