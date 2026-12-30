import XCTest
@testable import OpenComputerUseKit

final class WebAreaWaitTests: XCTestCase {
    private let wait = WebAreaWait()
    private let main = WebAreaWait.Window(pid: 42, windowID: 7)
    private let small = AccessibilityTreeLimits(maxNodeCount: 5)

    /// Re-walks one snapshot makes when its web area shows on re-walk `appearsOn` (0: first walk, nil: never).
    private func rewalks(
        _ window: WebAreaWait.Window? = nil,
        limits: AccessibilityTreeLimits = .defaults,
        visible: Bool = true,
        appearsOn: Int? = nil
    ) -> Int {
        var walks = 0, pauses = 0
        wait.run(for: window ?? main, limits: limits, hasWebArea: appearsOn == 0, visible: visible,
                 pause: { pauses += 1 }, rewalk: { walks += 1; return walks == appearsOn })
        XCTAssertEqual(walks, pauses)
        return walks
    }

    private func giveUp(limits: AccessibilityTreeLimits = .defaults) {
        XCTAssertEqual((0..<6).map { _ in rewalks(limits: limits) }, [30, 10, 3, 1, 0, 0])
    }

    func testAWindowWithoutAWebAreaSoonCostsNoWait() {
        giveUp()
    }

    func testALateWebAreaKeepsItsWait() {
        XCTAssertEqual(rewalks(appearsOn: 15), 15)
        XCTAssertEqual(rewalks(appearsOn: 0), 0)
        // The page reloads and its tree is late again.
        XCTAssertEqual(rewalks(appearsOn: 20), 20)
    }

    func testAPageThatMissesTheFirstWaitIsFoundByTheNext() {
        XCTAssertEqual(rewalks(), 30)
        XCTAssertEqual(rewalks(appearsOn: 8), 8)
        // That proves the window has pages, so the full wait is back.
        XCTAssertEqual(rewalks(appearsOn: 20), 20)
    }

    func testAPageThatShowsAfterGivingUpRestoresTheWait() {
        giveUp()
        XCTAssertEqual(rewalks(appearsOn: 0), 0)
        XCTAssertEqual(rewalks(appearsOn: 20), 20)
    }

    func testOtherWindowsAndProcessesKeepTheirWait() {
        giveUp()
        XCTAssertEqual(rewalks(.init(pid: 42, windowID: 8), appearsOn: 20), 20)
        // A restarted app gets new windows, also when it gets its old pid.
        XCTAssertEqual(rewalks(.init(pid: 42, windowID: 9), appearsOn: 20), 20)
        XCTAssertEqual(rewalks(.init(pid: 43, windowID: 7), appearsOn: 20), 20)
        XCTAssertEqual(rewalks(), 0)
    }

    func testASmallTreeLimitDoesNotEndTheWaitForALargerOne() {
        giveUp(limits: small)
        giveUp(limits: .init(maxDepth: 2))
        XCTAssertEqual(rewalks(appearsOn: 20), 20)
    }

    func testAWebAreaInALargerTreeDoesNotRestartTheWaitForASmallLimit() {
        giveUp(limits: small)
        XCTAssertEqual(rewalks(appearsOn: 0), 0)
        XCTAssertEqual(rewalks(limits: small), 0)
    }

    func testSmallAndLargeLimitsShareOneCountdownAfterALargeWalkFailed() {
        XCTAssertEqual(rewalks(), 30)
        XCTAssertEqual(rewalks(limits: small), 10)
        XCTAssertEqual(rewalks(), 3)
    }

    func testACoveredWindowNeitherWaitsNorCountsAsAFailure() {
        XCTAssertEqual(rewalks(visible: false), 0)
        XCTAssertEqual(rewalks(appearsOn: 20), 20)
    }
}
