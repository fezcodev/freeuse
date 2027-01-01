import AppKit
@preconcurrency import ApplicationServices
import CoreGraphics
import Darwin
import Foundation
import OpenComputerUseKit

/// Explicit local enrollment. The elevated shell only stages signed artifacts
/// into a protected directory and verifies the installer before executing it.
/// It never executes a repository script with administrator privileges.
@MainActor
enum LockedUseSettings {
    static func handle(arguments: [String]) throws -> Bool {
        guard arguments.first == "locked-use", arguments.count > 1,
              ["enable", "disable"].contains(arguments[1]) else { return false }
        guard arguments.count == 2 else {
            throw OpenComputerUseCLIError(message: "Usage: freeuse locked-use enable | disable | status")
        }
        let action = arguments[1]
        if action == "enable" { try enable() }
        else { try disable() }
        return true
    }

    private static func quote(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    private static func elevate(_ commands: String, why: String) throws {
        // AppleScript receives one data string through an argument, avoiding
        // interpolation into AppleScript syntax or shell command substitution.
        let script = "on run argv\nreturn do shell script (item 1 of argv) with prompt (item 2 of argv) with administrator privileges\nend run"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script, commands, why]
        let output = Pipe(); process.standardOutput = output
        try process.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw OpenComputerUseCLIError(message: "Not completed. Check with: freeuse locked-use status") }
        print(text, terminator: "")
    }
    private static func enable() throws {
        guard LockedUseSession.current().state == .unlocked else { throw OpenComputerUseCLIError(message: "Unlock the Mac first.") }
        guard let identity = try? LockedUseSigningIdentity.current() else {
            throw OpenComputerUseCLIError(message: "This FreeUse is not signed with an Apple certificate. Build it with LOCKED_USE=1 and CODESIGN_IDENTITY.")
        }
        guard identity.userID > 0, identity.signingIdentifier == PermissionSupport.freeUseBundleIdentifier,
              let team = identity.teamIdentifier else { throw OpenComputerUseCLIError(message: "Only the signed FreeUse engine can install its lock screen parts.") }
        let source = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/LockedUse")
        guard FileManager.default.fileExists(atPath: source.appendingPathComponent("OCULockInstaller").path) else {
            throw OpenComputerUseCLIError(message: "This FreeUse was built without its lock screen parts. Build it with LOCKED_USE=1.")
        }
        // Administrator staging has a protected parent; /tmp ancestry would
        // permit path replacement even when a leaf happens to be root owned.
        let requirement = "=identifier \"com.fezcodev.freeuse.locked-use.installer\" and anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
        let stageParent = "/Library/Application Support/FreeUseLockedUseStaging"
        let stage = stageParent + "/" + UUID().uuidString
        let shell = "set -eu\numask 077\n" +
            "/bin/test ! -L " + quote(stageParent) + "\n" +
            "/bin/mkdir -p " + quote(stageParent) + "\n" +
            "/usr/sbin/chown root:wheel " + quote(stageParent) + "\n" +
            "/bin/chmod -N " + quote(stageParent) + "\n" +
            "/bin/chmod 700 " + quote(stageParent) + "\n" +
            "/bin/mkdir " + quote(stage) + "\n" +
            "trap " + quote("/bin/rm -rf " + quote(stage)) + " EXIT\n" +
            "/usr/bin/ditto " + quote(source.path) + " " + quote(stage) + "\n" +
            "/usr/bin/ditto " + quote(Bundle.main.bundleURL.path) + " " + quote(stage + "/Client.app") + "\n" +
            "/usr/bin/find " + quote(stage) + " -type l -print -quit | /usr/bin/awk 'END { exit(NR != 0) }'\n" +
            "/usr/sbin/chown -hR -P root:wheel " + quote(stage) + "\n" +
            "/bin/chmod -RN " + quote(stage) + "\n" +
            "/bin/chmod -R go-w " + quote(stage) + "\n" +
            "/usr/bin/codesign --verify --strict -R " + quote(requirement) + " " + quote(stage + "/OCULockInstaller") + "\n" +
            quote(stage + "/OCULockInstaller") + " install " + quote(stage) + " " + String(identity.userID) + " production"
        try elevate(shell, why: "FreeUse wants to let agents use apps while this Mac is locked.")
        try requestPermissions()
    }

    private static func requestPermissions() throws {
        let team = try LockedUseSigningIdentity.current().teamIdentifier!
        // Verify the administrator-installed components before launching Guardian.
        _ = try LockedUseComponentValidation.current(team: team)
        let guardian = Process()
        guardian.executableURL = URL(fileURLWithPath: "/Library/Application Support/FreeUse/LockedUse/FreeUse Guardian.app/Contents/MacOS/OCUGuardian")
        guardian.arguments = ["--request-permissions"]
        try guardian.run()
        guardian.waitUntilExit()
        guard guardian.terminationStatus == 0 else {
            throw OpenComputerUseCLIError(message: "The parts are installed, but FreeUse Guardian could not ask for its permissions. Check with: freeuse locked-use status")
        }
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        if !CGPreflightScreenCaptureAccess() { _ = CGRequestScreenCaptureAccess() }
        print("Now allow FreeUse Guardian under Accessibility and Input Monitoring in System Settings, and FreeUse under Accessibility and Screen Recording. Then check with: freeuse locked-use status")
    }
    /// Runs the installed copy, which only an administrator can change. So it also works from a FreeUse that was
    /// rebuilt without the certificate.
    private static func disable() throws {
        guard LockedUseSession.current().state == .unlocked else { throw OpenComputerUseCLIError(message: "Unlock the Mac first.") }
        let installer = "/Library/Application Support/FreeUse/LockedUse/OCULockInstaller"
        guard FileManager.default.fileExists(atPath: installer) else { throw OpenComputerUseCLIError(message: "The lock screen parts of FreeUse are not installed.") }
        try elevate(quote(installer) + " recover", why: "FreeUse wants to remove its lock screen parts. Agents then can’t use apps while this Mac is locked.")
    }
}
