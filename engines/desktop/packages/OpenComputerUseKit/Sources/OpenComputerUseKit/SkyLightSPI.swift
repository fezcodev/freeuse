import ApplicationServices
import CoreGraphics
import Darwin
import Foundation

struct SkyLightSPICapability: Equatable, Sendable {
    let missingSymbols: [String]
    var feature: String = "click"

    var isAvailable: Bool {
        missingSymbols.isEmpty
    }

    var unavailableReason: String {
        if missingSymbols.isEmpty {
            return "available"
        }

        return "missing private \(feature) symbols: \(missingSymbols.joined(separator: ", "))"
    }
}

protocol WindowOcclusionControlling: AnyObject {
    var occlusionCapability: SkyLightSPICapability { get }

    @discardableResult
    func setWindowOcclusionNotificationsEnabled(_ enabled: Bool, windowID: CGWindowID) throws -> Bool
}

/// Runtime-only bridge for the private SkyLight functions used by `sky_click`
/// and `sky_key`.
///
/// The declarations and event-field recipe are derived
/// from the MIT-licensed Cua Driver and yabai implementations. Keep all
/// undocumented ABI in this file so a future macOS compatibility change has
/// one review boundary.
final class SkyLightSPI: WindowOcclusionControlling, @unchecked Sendable {
    static let shared = SkyLightSPI()

    private static let frameworkPath = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"
    private static let postToPidSymbol = "SLEventPostToPid"
    private static let setIntegerFieldSymbol = "SLEventSetIntegerValueField"
    private static let setWindowLocationSymbol = "CGEventSetWindowLocation"
    private static let mainConnectionSymbol = "SLSMainConnectionID"
    private static let enableWindowOcclusionNotificationsSymbol = "SLSPackagesEnableWindowOcclusionNotifications"
    // Read-only observation symbols used to replace fixed sleeps with polls.
    private static let copySpacesForWindowsSymbol = "SLSCopySpacesForWindows"
    private static let copyManagedDisplaySpacesSymbol = "SLSCopyManagedDisplaySpaces"
    private static let axElementGetWindowSymbol = "_AXUIElementGetWindow"
    // WindowServer reads the window's backing store on the GPU: works for
    // covered windows and for windows on inactive (fullscreen) Spaces where
    // ScreenCaptureKit fails, in ~10-40ms. The wrapper is the 4-argument form
    // (cid, windowIDs, count, options); 0x800 ignores the global clip shape.
    private static let hardwareCaptureWindowListSymbol = "SLSHWCaptureWindowList"
    private static let hardwareCaptureOptions: UInt32 = 0x800
    private static let applicationServicesPath = "/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices"

    private typealias PostToPidFunction = @convention(c) (pid_t, UnsafeMutableRawPointer?) -> Void
    private typealias SetIntegerFieldFunction = @convention(c) (UnsafeMutableRawPointer?, UInt32, Int64) -> Void
    // Cua's current Rust bridge models this private ABI as
    // (CGEventRef, double x, double y). Keeping the scalar form here avoids
    // relying on Swift's aggregate CGPoint calling convention.
    private typealias SetWindowLocationFunction = @convention(c) (UnsafeMutableRawPointer?, Double, Double) -> Void
    private typealias MainConnectionFunction = @convention(c) () -> UInt32
    // (cid, wid, enable, previousStateOut) — the out pointer is optional; the
    // ABI was read from the function prologue on macOS 27 (strb w21 / cbz x19).
    private typealias EnableWindowOcclusionNotificationsFunction = @convention(c) (UInt32, CGWindowID, UInt8, UnsafeMutablePointer<UInt8>?) -> Int32
    private typealias CopySpacesForWindowsFunction = @convention(c) (UInt32, Int32, CFArray) -> Unmanaged<CFArray>?
    private typealias CopyManagedDisplaySpacesFunction = @convention(c) (UInt32) -> Unmanaged<CFArray>?
    private typealias AXElementGetWindowFunction = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    private typealias HardwareCaptureWindowListFunction = @convention(c) (UInt32, UnsafePointer<CGWindowID>, Int32, UInt32) -> Unmanaged<CFArray>?

    private let frameworkHandle: UnsafeMutableRawPointer?
    private let applicationServicesHandle: UnsafeMutableRawPointer?
    private let postToPidFunction: PostToPidFunction?
    private let setIntegerFieldFunction: SetIntegerFieldFunction?
    private let setWindowLocationFunction: SetWindowLocationFunction?
    private let mainConnectionFunction: MainConnectionFunction?
    private let enableWindowOcclusionNotificationsFunction: EnableWindowOcclusionNotificationsFunction?
    private let copySpacesForWindowsFunction: CopySpacesForWindowsFunction?
    private let copyManagedDisplaySpacesFunction: CopyManagedDisplaySpacesFunction?
    private let axElementGetWindowFunction: AXElementGetWindowFunction?
    private let hardwareCaptureWindowListFunction: HardwareCaptureWindowListFunction?

    let capability: SkyLightSPICapability
    /// Occlusion keep-alive (`WindowOcclusionKeepAlive`) is a separate optional
    /// capability so a missing symbol never disables `sky_click` / `sky_key`.
    let occlusionCapability: SkyLightSPICapability

    private init() {
        let handle = dlopen(Self.frameworkPath, RTLD_LAZY | RTLD_GLOBAL)
        let appServicesHandle = dlopen(Self.applicationServicesPath, RTLD_LAZY | RTLD_GLOBAL)
        frameworkHandle = handle
        applicationServicesHandle = appServicesHandle
        postToPidFunction = Self.resolve(handle: handle, symbol: Self.postToPidSymbol)
        setIntegerFieldFunction = Self.resolve(handle: handle, symbol: Self.setIntegerFieldSymbol)
        setWindowLocationFunction = Self.resolve(handle: handle, symbol: Self.setWindowLocationSymbol)
        mainConnectionFunction = Self.resolve(handle: handle, symbol: Self.mainConnectionSymbol)
        enableWindowOcclusionNotificationsFunction = Self.resolve(handle: handle, symbol: Self.enableWindowOcclusionNotificationsSymbol)
        copySpacesForWindowsFunction = Self.resolve(handle: handle, symbol: Self.copySpacesForWindowsSymbol)
        copyManagedDisplaySpacesFunction = Self.resolve(handle: handle, symbol: Self.copyManagedDisplaySpacesSymbol)
        axElementGetWindowFunction = Self.resolve(handle: appServicesHandle, symbol: Self.axElementGetWindowSymbol)
        hardwareCaptureWindowListFunction = Self.resolve(handle: handle, symbol: Self.hardwareCaptureWindowListSymbol)

        var missingSymbols: [String] = []
        if postToPidFunction == nil {
            missingSymbols.append(Self.postToPidSymbol)
        }
        if setIntegerFieldFunction == nil {
            missingSymbols.append(Self.setIntegerFieldSymbol)
        }
        if setWindowLocationFunction == nil {
            missingSymbols.append(Self.setWindowLocationSymbol)
        }
        capability = SkyLightSPICapability(missingSymbols: missingSymbols)

        var missingOcclusionSymbols: [String] = []
        if mainConnectionFunction == nil {
            missingOcclusionSymbols.append(Self.mainConnectionSymbol)
        }
        if enableWindowOcclusionNotificationsFunction == nil {
            missingOcclusionSymbols.append(Self.enableWindowOcclusionNotificationsSymbol)
        }
        occlusionCapability = SkyLightSPICapability(missingSymbols: missingOcclusionSymbols, feature: "occlusion")
    }

    // MARK: - Observation (read-only; nil when the symbol is absent)

    /// Space ids the window currently belongs to.
    func spaces(forWindow windowID: CGWindowID) -> [UInt64]? {
        guard let mainConnectionFunction, let copySpacesForWindowsFunction else { return nil }
        let result = copySpacesForWindowsFunction(mainConnectionFunction(), 0x7, [NSNumber(value: windowID)] as CFArray)?.takeRetainedValue()
        return (result as? [NSNumber])?.map(\.uint64Value)
    }

    /// User (type 0) Space ids per display, keyed by display identifier.
    func managedDisplaySpaces() -> [String: [UInt64]]? {
        guard let mainConnectionFunction, let copyManagedDisplaySpacesFunction else { return nil }
        guard let displays = copyManagedDisplaySpacesFunction(mainConnectionFunction())?.takeRetainedValue() as? [[String: Any]] else { return nil }
        var result: [String: [UInt64]] = [:]
        for display in displays {
            let identifier = display["Display Identifier"] as? String ?? UUID().uuidString
            result[identifier] = ((display["Spaces"] as? [[String: Any]]) ?? []).compactMap { space in
                guard (space["type"] as? NSNumber)?.intValue == 0 else { return nil }
                return (space["id64"] as? NSNumber)?.uint64Value
            }
        }
        return result
    }

    /// Capture one window's backing store (retina scale). nil when the symbol is
    /// absent or WindowServer returned nothing; callers fall back to SCK.
    func hardwareCaptureWindow(_ windowID: CGWindowID) -> CGImage? {
        guard let mainConnectionFunction, let hardwareCaptureWindowListFunction else { return nil }
        var id = windowID
        guard let array = hardwareCaptureWindowListFunction(mainConnectionFunction(), &id, 1, Self.hardwareCaptureOptions)?.takeRetainedValue(),
              CFArrayGetCount(array) > 0
        else { return nil }
        let image = unsafeBitCast(CFArrayGetValueAtIndex(array, 0), to: CGImage.self)
        return image.width > 0 && image.height > 0 ? image : nil
    }

    /// CGWindowID behind an AX window element.
    func windowID(for element: AXUIElement) -> CGWindowID? {
        guard let axElementGetWindowFunction else { return nil }
        var windowID: CGWindowID = 0
        guard axElementGetWindowFunction(element, &windowID) == .success, windowID != 0 else { return nil }
        return windowID
    }

    /// Enable or disable WindowServer occlusion notifications for one window of
    /// another process. Returns the previous state. Disabling pins the target's
    /// AppKit `occlusionState` at its current value.
    @discardableResult
    func setWindowOcclusionNotificationsEnabled(_ enabled: Bool, windowID: CGWindowID) throws -> Bool {
        guard let mainConnectionFunction, let enableWindowOcclusionNotificationsFunction else {
            throw ComputerUseError.message("occlusion keep-alive is unavailable: \(occlusionCapability.unavailableReason)")
        }

        var previous: UInt8 = 0
        let status = enableWindowOcclusionNotificationsFunction(mainConnectionFunction(), windowID, enabled ? 1 : 0, &previous)
        guard status == 0 else {
            throw ComputerUseError.message("SLSPackagesEnableWindowOcclusionNotifications failed (CGError \(status))")
        }
        return previous != 0
    }

    func postToPid(_ event: CGEvent, pid: pid_t) throws {
        try requireUsableComputerUseSession()
        guard let postToPidFunction else {
            throw unavailableError()
        }

        postToPidFunction(pid, opaquePointer(for: event))
    }

    func setIntegerField(_ event: CGEvent, field: UInt32, value: Int64) throws {
        guard let setIntegerFieldFunction else {
            throw unavailableError()
        }

        setIntegerFieldFunction(opaquePointer(for: event), field, value)
    }

    func setWindowLocation(_ event: CGEvent, point: CGPoint) throws {
        guard let setWindowLocationFunction else {
            throw unavailableError()
        }

        setWindowLocationFunction(opaquePointer(for: event), point.x, point.y)
    }

    private func unavailableError() -> ComputerUseError {
        ComputerUseError.message(
            "click_method 'sky_click' is unavailable: \(capability.unavailableReason)"
        )
    }

    private func opaquePointer(for event: CGEvent) -> UnsafeMutableRawPointer {
        Unmanaged.passUnretained(event).toOpaque()
    }

    private static func resolve<T>(handle: UnsafeMutableRawPointer?, symbol: String) -> T? {
        guard let handle, let pointer = dlsym(handle, symbol) else {
            return nil
        }

        return unsafeBitCast(pointer, to: T.self)
    }
}
