import ApplicationServices
import Foundation

/// Tells whether a scroll moved anything. A posted wheel event gives no answer, and a page that its app
/// has stopped behind other windows drops or delays it. So this reads where a few elements near the
/// scroll point are, before and after.
enum ScrollMovement: Equatable {
    case moved
    case still
    case unknown

    static let sampleLimit = 12

    /// Content is what lies around the scroll point; the smallest elements that contain it come first.
    static func sampleIndexes(frames: [CGRect], around point: CGPoint, limit: Int = sampleLimit) -> [Int] {
        let candidates = frames.indices.filter { !frames[$0].isEmpty }
        let containing = candidates.filter { frames[$0].contains(point) }
            .sorted { frames[$0].width * frames[$0].height < frames[$1].width * frames[$1].height }
            .prefix(limit / 3)
        let taken = Set(containing)
        func distance(_ index: Int) -> CGFloat { hypot(frames[index].midX - point.x, frames[index].midY - point.y) }
        let near = candidates.filter { !taken.contains($0) }.sorted { distance($0) < distance($1) }
        return Array(containing) + near.prefix(limit - containing.count)
    }

    /// Only content can show that nothing moved: a row at the scroll point, or a document larger than the
    /// window. The window and its panes also stand still around content that an app draws itself. A row is
    /// flat beside the named element, or beside the window without one.
    static func includesContent(frames: [CGRect], at point: CGPoint, in target: CGRect?, windowSize: CGSize) -> Bool {
        let rowHeight = min(target?.height ?? windowSize.height, windowSize.height) / 8
        return frames.contains { frame in
            frame.contains(point)
                && (frame.height <= rowHeight || frame.width > windowSize.width * 1.1 || frame.height > windowSize.height * 1.1)
        }
    }

    /// An element that is gone counts as moved: lists reuse or drop the rows that leave the window.
    static func compare(before: [CGPoint?], after: [CGPoint?]) -> ScrollMovement {
        let pairs = zip(before, after).compactMap { old, new in old.map { ($0, new) } }
        guard !pairs.isEmpty else { return .unknown }
        return pairs.contains { old, new in
            guard let new else { return true }
            return abs(old.x - new.x) >= 1 || abs(old.y - new.y) >= 1
        } ? .moved : .still
    }

    /// Runs `scroll`, and waits for the first element to move. Without content among them, standing still says nothing.
    static func observe(
        positions: () -> [CGPoint?],
        includesContent: Bool,
        sleep: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) },
        scroll: () throws -> Void
    ) rethrows -> ScrollMovement {
        let before = positions()
        try scroll()
        var waited: TimeInterval = 0
        while true {
            let outcome = compare(before: before, after: positions())
            if outcome != .still { return outcome }
            if waited >= (includesContent ? 0.6 : 0.2) { return includesContent ? .still : .unknown }
            sleep(0.1)
            waited += 0.1
        }
    }

    func note(windowMayBeStopped: Bool) -> String? {
        let covered = windowMayBeStopped
            ? " This window was covered when it was first read, and many apps stop a page that nobody can see. It may scroll once the window shows again, so do not repeat this."
            : ""
        switch self {
        case .moved:
            return nil
        case .unknown:
            return "Scroll sent, but FreeUse could not check whether the content moved. Compare the screenshots." + covered
        case .still:
            return "Scroll sent, but nothing moved. The content may be at its end, or the app did not handle the scroll." + covered
        }
    }
}
