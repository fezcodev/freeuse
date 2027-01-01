import Darwin
import Foundation

/// The processes that shield the screen while an agent uses the locked Mac. The service has them started before it
/// unlocks the screen, and they end after it is locked again. So an unlocked screen without one is the user's own.
enum LockedUseGuards {
    private static let paths = ["FreeUse/LockedUse/FreeUse Guardian.app", "OpenComputerUse/LockedUse/OCU Guardian.app"]
        .map { "/Library/Application Support/\($0)/Contents/MacOS/OCUGuardian" }
    static func openComputerUseIsInstalled() -> Bool { FileManager.default.fileExists(atPath: "/Library/Application Support/OpenComputerUse/LockedUse") }

    /// An unreadable process list counts as a guard.
    static func areRunning() -> Bool {
        var pids = [pid_t](repeating: 0, count: Int(max(0, proc_listallpids(nil, 0))) + 256)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        guard count > 0 else { return true }
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        return pids.prefix(Int(count)).contains { pid in
            proc_pidpath(pid, &path, UInt32(path.count)) > 0 && paths.contains { strcmp(path, $0) == 0 }
        }
    }
}
