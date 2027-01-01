import Foundation
import os
import Security

/// Opens and closes the gate in front of the lock screen plug-in (see LockedUseAuthorizationRules.gateRight).
/// Works on its own queue: macOS may be waiting for the service while it holds its rules.
public final class LockedUseGate: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.fezcodev.freeuse.locked-use.gate")
    private let mutex = NSLock()
    private let write: @Sendable (Bool) throws -> Void
    private var wanted = false
    private var written: Bool?
    private var working = false

    /// `write` must throw when it could not set the gate. Tests pass their own.
    public init(write: @escaping @Sendable (Bool) throws -> Void) { self.write = write }

    public var isOpen: Bool { mutex.lock(); defer { mutex.unlock() }; return wanted && written == true }

    /// Called again and again with the current wish, so a failed write is repeated.
    public func set(open: Bool) {
        mutex.lock()
        wanted = open
        let needed = written != open && !working
        if needed { working = true }
        mutex.unlock()
        guard needed else { return }
        queue.async { [self] in
            let done = (try? write(open)) != nil
            mutex.lock()
            // After a failure nobody knows what stands there.
            written = done ? open : nil
            working = false
            mutex.unlock()
            Logger(subsystem: "com.fezcodev.freeuse.locked-use", category: "Gate").notice("open=\(open, privacy: .public) written=\(done, privacy: .public)")
        }
    }

    public static func writeRule(open: Bool) throws {
        var reference: AuthorizationRef?
        let created = AuthorizationCreate(nil, nil, [], &reference)
        guard created == errAuthorizationSuccess, let reference else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(created)) }
        defer { AuthorizationFree(reference, []) }
        let status = AuthorizationRightSet(reference, LockedUseAuthorizationRules.gateRight,
            LockedUseAuthorizationRules.gate(open: open) as NSDictionary, nil, nil, nil)
        guard status == errAuthorizationSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}
