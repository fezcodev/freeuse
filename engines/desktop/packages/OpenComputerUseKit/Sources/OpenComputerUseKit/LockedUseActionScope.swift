import Darwin
import Foundation

/// App-agent requests are serialized across the process. This scope follows
/// synchronous dispatch onto AppKit's main thread as well as capture workers;
/// it cannot be selected from MCP arguments or environment variables.
public enum LockedUseActionScope {
    private final class Storage: @unchecked Sendable {
        let lock = NSLock()
        var validator: (@Sendable () throws -> Void)?
    }
    private static let storage = Storage()

    public static func withValidator<T>(_ validator: @escaping @Sendable () throws -> Void,
                                        body: () throws -> T) rethrows -> T {
        storage.lock.lock()
        precondition(storage.validator == nil, "GUI request dispatch must be serialized")
        storage.validator = validator
        storage.lock.unlock()
        defer {
            storage.lock.lock(); storage.validator = nil; storage.lock.unlock()
        }
        return try body()
    }

    /// Leased captures must use the ScreenCaptureKit path verified by the
    /// protected validation flow, rather than the optional hardware shortcut.
    static var requiresScreenCaptureKit: Bool {
        storage.lock.lock(); defer { storage.lock.unlock() }
        return storage.validator != nil
    }

    static func validate() throws {
        storage.lock.lock(); let validator = storage.validator; storage.lock.unlock()
        if let validator { try validator() }
        else if FileManager.default.fileExists(atPath: LockedUseIPCEndpoint.observer.path) {
            // An unscoped caller must not use a desktop temporarily unlocked for another client.
            try requireUsersOwnScreen(phase: {
                let observer = try LockedUseIPCClient(endpoint: .observer, brokerRequirement: LockedUseSigningIdentity.brokerRequirement())
                defer { observer.close() }
                return try observer.request(.init(operation: .status)).phase
            }, guardsRun: LockedUseGuards.areRunning)
        }
        else if LockedUseGuards.openComputerUseIsInstalled(), LockedUseGuards.areRunning() { throw screenInUse }
    }

    public static let screenInUse = ComputerUseError.stateUnavailable("The Mac is locked, and another agent is using it. Only one can at a time: try again in a minute.")

    /// The service may be broken, or answer only a differently signed build. That must not cost the user the
    /// app control of an unlocked Mac, so then the guard processes decide.
    static func requireUsersOwnScreen(phase: () throws -> LockedUseStateMachine.Phase, guardsRun: () -> Bool) throws {
        let usable = (try? phase()).map { $0 == .idle || $0 == .awaitingManualUnlock } ?? !guardsRun()
        guard usable else { throw screenInUse }
    }
}
