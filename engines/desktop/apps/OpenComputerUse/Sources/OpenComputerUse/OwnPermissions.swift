import Darwin
import Foundation
import OpenComputerUseKit

/// macOS checks Accessibility and Screen Recording for the process responsible for this one: normally
/// whatever started it, such as node or a terminal. FreeUse asks for them under its own name instead.
enum OwnPermissions {
    private static let marker = "FREEUSE_OWN_PERMISSIONS"

    /// Replaces this process with itself, responsible for itself. PID, arguments and stdio stay the same.
    /// The calls are not in Apple's headers. Without them, the permissions of the starting process count.
    static func claim() {
        guard PermissionSupport.isFreeUse else { return }
        // Set by the attempt below: never try twice.
        guard getenv(marker) == nil else {
            unsetenv(marker)
            return
        }

        typealias ResponsiblePID = @convention(c) (pid_t) -> pid_t
        typealias SetDisclaim = @convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32) -> Int32
        let anyLibrary = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        guard let responsible = dlsym(anyLibrary, "responsibility_get_pid_responsible_for_pid"),
              let disclaim = dlsym(anyLibrary, "responsibility_spawnattrs_setdisclaim"),
              unsafeBitCast(responsible, to: ResponsiblePID.self)(getpid()) != getpid(),
              let executable = Bundle.main.executablePath
        else { return }

        var attributes: posix_spawnattr_t?
        guard posix_spawnattr_init(&attributes) == 0 else { return }
        defer { posix_spawnattr_destroy(&attributes) }
        guard posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETEXEC)) == 0,
              unsafeBitCast(disclaim, to: SetDisclaim.self)(&attributes, 1) == 0
        else { return }

        setenv(marker, "1", 1)
        // Returns only on failure.
        posix_spawn(nil, executable, nil, &attributes, CommandLine.unsafeArgv, environ)
        unsetenv(marker)
    }
}
