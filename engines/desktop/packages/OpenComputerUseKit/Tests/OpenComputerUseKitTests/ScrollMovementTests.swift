import CoreGraphics
import XCTest
@testable import OpenComputerUseKit

final class ScrollMovementTests: XCTestCase {
    func testAScrollThatMovesNothingIsNotReportedAsASuccess() {
        var slept: TimeInterval = 0
        let still = ScrollMovement.observe(positions: { [CGPoint(x: 1, y: 2), nil] }, sleep: { slept += $0 }, scroll: {})
        XCTAssertEqual(still, .still)
        XCTAssertEqual(slept, 0.6, accuracy: 0.11)
        XCTAssertTrue(still.note(windowMayBeStopped: false)?.contains("nothing moved") == true)
        XCTAssertTrue(still.note(windowMayBeStopped: true)?.contains("covered") == true)
        XCTAssertNil(ScrollMovement.moved.note(windowMayBeStopped: true))
    }

    func testALateMoveIsFound() {
        var y: CGFloat = 100, slept = 0
        XCTAssertEqual(ScrollMovement.observe(positions: { [CGPoint(x: 0, y: y)] }, sleep: { _ in slept += 1; if slept == 3 { y = 40 } }, scroll: {}), .moved)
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
}
