// Stands in for the engine: takes its own permissions like OwnPermissions.swift, then says which it has.
import ApplicationServices
import Foundation
if getenv("SELF") == nil {
    typealias SetDisclaim = @convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32) -> Int32
    let f = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_spawnattrs_setdisclaim"), to: SetDisclaim.self)
    var a: posix_spawnattr_t?
    posix_spawnattr_init(&a); posix_spawnattr_setflags(&a, Int16(POSIX_SPAWN_SETEXEC)); _ = f(&a, 1)
    setenv("SELF", "1", 1)
    posix_spawn(nil, Bundle.main.executablePath!, nil, &a, CommandLine.unsafeArgv, environ)
}
import ScreenCaptureKit
let wait = DispatchSemaphore(value: 0)
var seen = "no answer"
SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { content, error in
    seen = content.map { "yes, \($0.windows.count) windows" } ?? "no (\((error as NSError?)?.code ?? 0))"
    wait.signal()
}
_ = wait.wait(timeout: .now() + 8)
print("really sees the screen: \(seen); accessibility \(AXIsProcessTrusted()), screenshots \(CGPreflightScreenCaptureAccess()), as \(Bundle.main.bundleIdentifier ?? "none")")
