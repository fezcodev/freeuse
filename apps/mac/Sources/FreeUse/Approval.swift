import LocalAuthentication

enum ApprovalError: Error {
    case cancelled
    case unavailable(String)
}

protocol Approving: AnyObject {
    func approve(_ reason: String) async throws
    func cancel()
}

/// Touch ID, Apple Watch or the Mac's password, asked by macOS itself.
final class OwnerApproval: Approving {
    private var context: LAContext?

    func approve(_ reason: String) async throws {
        let context = LAContext()
        self.context = context
        defer { if self.context === context { self.context = nil } }
        do {
            guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) else { throw ApprovalError.cancelled }
        } catch let error as LAError {
            switch error.code {
            case .userCancel, .appCancel, .systemCancel, .authenticationFailed: throw ApprovalError.cancelled
            case .passcodeNotSet: throw ApprovalError.unavailable("Set a password for this Mac first. FreeUse asks for it before agents get more.")
            default: throw ApprovalError.unavailable("macOS could not check that it’s you. \(error.localizedDescription)")
            }
        }
    }

    func cancel() { context?.invalidate() }
}
