import CoreGraphics
import Foundation

/// Waits for a lazily built web tree, and stops waiting for a window that never shows one.
///
/// Each failed wait cuts the window's next one to a third: 30 re-walks, then 10, 3, 1 and none.
/// The short ones are for a slow machine, where the page can miss the first wait.
///
/// Remembered per window, not per process: a file dialog has no web area, and
/// must not end the wait for the pages of the browser that opened it.
final class WebAreaWait: @unchecked Sendable {
    static let shared = WebAreaWait()

    /// Window IDs are unique within a login session, so a restarted app never
    /// matches an old entry, even with a reused pid.
    struct Window: Hashable {
        let pid: pid_t
        let windowID: CGWindowID
    }

    private struct Failure {
        let limits: AccessibilityTreeLimits
        let nextAttempts: Int
    }

    // A lazy web engine can need up to ~2 s after the accessibility flags before its tree exists.
    static let attempts = 30
    static let interval: TimeInterval = 0.1

    private let lock = NSLock()
    private var failures: [Window: Failure] = [:]

    /// Call after the first walk. Re-walks until `rewalk` reports a web area or the window's attempts run out.
    /// A window that is not `visible` drops its web tree, so it proves nothing.
    func run(
        for window: Window,
        limits: AccessibilityTreeLimits,
        hasWebArea: Bool,
        visible: Bool,
        pause: () -> Void = { Thread.sleep(forTimeInterval: WebAreaWait.interval) },
        rewalk: () -> Bool
    ) {
        guard hasWebArea || visible else { return }
        // A small `max_tree_nodes` can cut the web area off, so what a smaller walk
        // missed says nothing about this one.
        let failure = lock.withLock { failures[window] }.flatMap { $0.limits.covers(limits) ? $0 : nil }
        var found = hasWebArea
        if !found {
            let start = TimingLog.now()
            let attempts = failure?.nextAttempts ?? Self.attempts
            var rewalks = 0
            while !found, rewalks < attempts {
                pause()
                rewalks += 1
                found = rewalk()
            }
            TimingLog.log("snapshot.web_area_wait rewalks=\(rewalks) found=\(found)", since: start)
            if !found {
                lock.withLock { failures[window] = Failure(limits: failure?.limits ?? limits, nextAttempts: attempts / 3) }
            }
        }
        if found, failure != nil {
            lock.withLock { failures[window] = nil }
        }
    }
}

private extension AccessibilityTreeLimits {
    func covers(_ other: AccessibilityTreeLimits) -> Bool {
        maxNodeCount >= other.maxNodeCount && maxDepth >= other.maxDepth
    }
}
