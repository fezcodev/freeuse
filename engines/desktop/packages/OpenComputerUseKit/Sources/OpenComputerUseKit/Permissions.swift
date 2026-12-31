import ApplicationServices
import AppKit
import Foundation

public enum SystemPermissionKind: String, CaseIterable, Sendable {
    case accessibility
    case screenRecording

    public var title: String {
        switch self {
        case .accessibility:
            return "Accessibility"
        case .screenRecording:
            return "Screenshots"
        }
    }

    public var subtitle: String {
        let appName = PermissionSupport.currentBundleDisplayName()
        switch self {
        case .accessibility:
            return "Allows \(appName) to access app interfaces"
        case .screenRecording:
            return "\(appName) uses screenshots to know where to click"
        }
    }

    public var settingsURL: URL {
        switch self {
        case .accessibility:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        case .screenRecording:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
        }
    }

    public var dragInstruction: String {
        let appName = PermissionSupport.currentBundleDisplayName()
        switch self {
        case .accessibility:
            return "Drag \(appName) above to allow Accessibility"
        case .screenRecording:
            return "Drag \(appName) above to allow Screenshots"
        }
    }

    public var systemSettingsTitle: String {
        switch self {
        case .accessibility:
            return "Accessibility"
        case .screenRecording:
            return "Screen & System Audio Recording"
        }
    }

    public var symbolName: String {
        switch self {
        case .accessibility:
            return "figure.arms.open"
        case .screenRecording:
            return "camera.viewfinder"
        }
    }
}

public struct PermissionDiagnostics: Sendable {
    public let accessibilityTrusted: Bool
    public let screenCaptureGranted: Bool

    /// Asks macOS and not its database: a permission stays listed there after a new build has lost it.
    public static func current() -> PermissionDiagnostics {
        PermissionDiagnostics(
            accessibilityTrusted: AXIsProcessTrusted(),
            screenCaptureGranted: CGPreflightScreenCaptureAccess()
        )
    }

    public var summary: String {
        "Permissions: accessibility=\(accessibilityTrusted ? "granted" : "missing"), screenRecording=\(screenCaptureGranted ? "granted" : "missing")"
    }

    /// A read-only snapshot for host integrations; does not request permissions.
    public func jsonText() throws -> String {
        let payload: [String: Any] = [
            "platform": "macos",
            "accessibilityTrusted": accessibilityTrusted,
            "screenCaptureGranted": screenCaptureGranted,
            "allGranted": allGranted,
            "missingPermissions": missingPermissions.map(\.rawValue),
        ]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    public var missingPermissions: [SystemPermissionKind] {
        SystemPermissionKind.allCases.filter { !isGranted($0) }
    }

    public func isGranted(_ permission: SystemPermissionKind) -> Bool {
        switch permission {
        case .accessibility:
            return accessibilityTrusted
        case .screenRecording:
            return screenCaptureGranted
        }
    }

    public var allGranted: Bool {
        accessibilityTrusted && screenCaptureGranted
    }
}

public enum PermissionSupport {
    public static let bundleDisplayName = "Open Computer Use"
    public static let bundleIdentifier = "com.ifuryst.opencomputeruse"
    public static let developmentBundleDisplayName = "Open Computer Use (Dev)"
    public static let developmentBundleIdentifier = "com.ifuryst.opencomputeruse.dev"
    private static let freeUseBundleIdentifier = "com.fezcodev.freeuse.open-computer-use"

    public static func currentBundleDisplayName(bundle: Bundle = .main) -> String {
        let displayName = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
        let bundleName = bundle.object(forInfoDictionaryKey: kCFBundleNameKey as String) as? String

        return displayName ?? bundleName ?? (isDevelopmentBundleIdentifier(bundle.bundleIdentifier) ? developmentBundleDisplayName : bundleDisplayName)
    }

    public static func isOpenComputerUseBundleIdentifier(_ bundleIdentifier: String?) -> Bool {
        bundleIdentifier == Self.bundleIdentifier || bundleIdentifier == developmentBundleIdentifier
    }

    public static var isFreeUse: Bool {
        Bundle.main.bundleIdentifier == freeUseBundleIdentifier
    }

    /// The app this engine runs in. Never another installed copy: that one has its own permissions and version.
    public static func currentAppBundleURL() -> URL? {
        let bundleURL = Bundle.main.bundleURL.standardizedFileURL
        guard bundleURL.pathExtension == "app",
              isFreeUse || isOpenComputerUseBundleIdentifier(Bundle.main.bundleIdentifier)
        else {
            return nil
        }

        return bundleURL
    }

    public static func openSystemSettings(for permission: SystemPermissionKind) {
        NSWorkspace.shared.open(permission.settingsURL)
    }

    public static func requestAccessibilityPrompt() {
        let options: NSDictionary = ["AXTrustedCheckOptionPrompt": true]
        _ = AXIsProcessTrustedWithOptions(options)
    }

    /// macOS then names this app in System Settings. From 27.3 on it offers only apps that asked.
    public static func request(_ permission: SystemPermissionKind) {
        switch permission {
        case .accessibility: requestAccessibilityPrompt()
        case .screenRecording: _ = CGRequestScreenCaptureAccess()
        }
    }

    /// The FreeUse app explains the permissions itself. Opens it, if this engine is FreeUse's and the app is installed.
    @MainActor
    public static func openFreeUseApp() -> Bool {
        guard isFreeUse, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.fezcodev.freeuse") else { return false }
        return NSWorkspace.shared.open(app)
    }

    private static func isDevelopmentBundleIdentifier(_ bundleIdentifier: String?) -> Bool {
        bundleIdentifier == developmentBundleIdentifier
    }
}
