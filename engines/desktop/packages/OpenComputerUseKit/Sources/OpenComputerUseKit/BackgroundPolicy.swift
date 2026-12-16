import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// FreeUse has no foreground mode. Enforce at delivery, not just in the schema.
enum BackgroundPolicy {
    static func requireInputTarget(_ snapshot: AppSnapshot) throws {
        guard snapshot.mode != .fixture else { return }
        let app = snapshot.app.runningApplication
        guard !app.isTerminated, !app.isHidden, app.processIdentifier == snapshot.app.pid else {
            throw ComputerUseError.stateUnavailable("Strict background mode requires a running, non-hidden input target.")
        }
        if let window = snapshot.windowElement {
            var value: CFTypeRef?
            let result = AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &value)
            guard result == .attributeUnsupported || (result == .success && (value as? Bool) == false) else {
                throw ComputerUseError.stateUnavailable("Strict background mode cannot verify an unminimized target. Read the window again.")
            }
        }
    }

    static func requireClickable(_ record: ElementRecord) throws {
        if isSnapshotRootRole(record.role) || record.role == "AXApplication" || record.role == "AXDockItem" {
            throw ComputerUseError.message("Strict background mode refuses app, window and sheet activation. Target a control instead.")
        }
        if record.role == "AXTextField" || record.role == "AXTextArea" {
            throw ComputerUseError.message("Strict background mode will not focus a text field. Use set_value or type into an already focused field.")
        }
        if record.rawActions.contains(where: { $0.caseInsensitiveCompare("AXOpen") == .orderedSame }) {
            throw ComputerUseError.message("Strict background mode refuses an open action.")
        }
    }

    static func requireSecondaryAction(_ action: String, on record: ElementRecord) throws {
        // Check the resolved raw action: display names and exact AX names are both accepted.
        switch action.lowercased() {
        case "axincrement", "axdecrement", "axscrollupbypage", "axscrolldownbypage",
             "axscrollleftbypage", "axscrollrightbypage":
            return
        case "axpress", "axconfirm", "axpick", "axshowmenu":
            try requireClickable(record)
        default:
            throw ComputerUseError.message("Strict background mode refuses this secondary accessibility action.")
        }
    }

    static func requireKey(_ key: ParsedKeyPress) throws {
        let flags = key.modifiers.reduce(CGEventFlags(rawValue: 0)) { $0.union($1.flag) }
        // Limit command chords to editing, and exclude common Space and system shortcuts.
        if flags.contains(.maskCommand) {
            let editing = ["a", "c", "v", "x", "z", "left", "right", "up", "down", "arrowleft", "arrowright", "arrowup", "arrowdown"]
            if flags.subtracting([.maskCommand, .maskShift]).isEmpty, editing.contains(key.displayValue) { return }
        } else if !flags.contains(.maskControl) || ["a", "b", "d", "e", "f", "h", "k", "n", "p", "u", "w", "y"].contains(key.displayValue) {
            return
        }
        throw ComputerUseError.message("Strict background mode refuses this shortcut. Use targeted editing keys.")
    }
}
