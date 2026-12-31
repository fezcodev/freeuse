// Uses the app like a person or VoiceOver: reads the accessibility tree, presses, drags, types.
import AppKit
let args = Array(CommandLine.arguments.dropFirst())
func value(_ e: AXUIElement, _ a: String) -> CFTypeRef? { var r: CFTypeRef?; return AXUIElementCopyAttributeValue(e, a as CFString, &r) == .success ? r : nil }
func text(_ e: AXUIElement, _ a: String) -> String { (value(e, a) as? String) ?? "" }
func rect(_ e: AXUIElement) -> CGRect {
    var p = CGPoint.zero, s = CGSize.zero
    if let v = value(e, "AXPosition") { AXValueGetValue(v as! AXValue, .cgPoint, &p) }
    if let v = value(e, "AXSize") { AXValueGetValue(v as! AXValue, .cgSize, &s) }
    return CGRect(origin: p, size: s)
}
func label(_ e: AXUIElement) -> String { [text(e, "AXTitle"), text(e, "AXDescription"), (value(e, "AXValue") as? String) ?? "", text(e, "AXPlaceholderValue")].filter { !$0.isEmpty }.joined(separator: " | ") }
func app(_ id: String) -> NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: id).first }
func root(_ id: String) -> AXUIElement { guard let a = app(id) else { print("not running: \(id)"); exit(1) }; return AXUIElementCreateApplication(a.processIdentifier) }
func kids(_ e: AXUIElement) -> [AXUIElement] { value(e, "AXChildren") as? [AXUIElement] ?? [] }
func walk(_ e: AXUIElement, _ depth: Int = 0, _ f: (AXUIElement, Int) -> Bool) -> Bool { if f(e, depth) { return true }; if depth > 40 { return false }; for k in kids(e) where walk(k, depth + 1, f) { return true }; return false }
func find(_ id: String, _ want: String) -> AXUIElement? {
    var hit: AXUIElement?
    let usable: Set = ["AXButton", "AXCheckBox", "AXRadioButton", "AXSwitch", "AXTextField"]
    for (exact, any) in [(true, false), (true, true), (false, false), (false, true)] {
        for w in value(root(id), "AXWindows") as? [AXUIElement] ?? [] {
            _ = walk(w) { e, _ in let l = label(e); guard any || usable.contains(text(e, "AXRole")) else { return false }; if exact ? l.components(separatedBy: " | ").contains(want) : l.contains(want), rect(e).width > 0 { hit = e; return true }; return false }
            if hit != nil { return hit }
        }
    }
    return nil
}
func post(_ t: CGEventType, _ p: CGPoint) {
    guard let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left) else { return }
    e.flags = []; if t != .mouseMoved { e.setIntegerValueField(.mouseEventClickState, value: 1) }; e.post(tap: .cghidEventTap)
}
final class Source: NSView, NSDraggingSource {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDragged(with event: NSEvent) {
        let item = NSDraggingItem(pasteboardWriter: NSURL(fileURLWithPath: args[1])); item.setDraggingFrame(bounds, contents: NSWorkspace.shared.icon(forFile: args[1]))
        beginDraggingSession(with: [item], event: event, source: self)
    }
    func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor c: NSDraggingContext) -> NSDragOperation { [.copy, .generic, .link] }
    func draggingSession(_ s: NSDraggingSession, endedAt p: NSPoint, operation: NSDragOperation) { print("dropped, operation \(operation.rawValue)"); exit(0) }
}
func nap(_ s: Double) { Thread.sleep(forTimeInterval: s) }
let n = args.dropFirst().compactMap { Double($0) }
switch args[0] {
case "trusted": print(AXIsProcessTrusted(), CGPreflightScreenCaptureAccess())
case "tree":
    let top: [AXUIElement] = args.count > 2 && args[2] == "all" ? [root(args[1])] : value(root(args[1]), "AXWindows") as? [AXUIElement] ?? []
    for w in top { _ = walk(w) { e, d in
        var actions: CFArray?; AXUIElementCopyActionNames(e, &actions)
        let r = rect(e), acts = (actions as? [String] ?? []).map { $0.components(separatedBy: "\n")[0] }.filter { !["AXShowMenu", "AXScrollToVisible", "AXRaise", "AXShowDefaultUI", "AXShowAlternateUI"].contains($0) }
        let v = (value(e, "AXValue") as? NSNumber).map { " = \($0)" } ?? ""
        print(String(repeating: "  ", count: d) + text(e, "AXRole") + " \"\(label(e))\"\(v) \(Int(r.minX)),\(Int(r.minY)) \(Int(r.width))x\(Int(r.height)) \(acts)" + ((value(e, "AXEnabled") as? Bool) == false ? " off" : "")); return false } }
case "press":
    guard let e = find(args[1], args[2]) else { print("NOT FOUND \(args[2])"); exit(1) }
    let action = args.count > 3 ? args[3] : "AXPress"
    var names: CFArray?; AXUIElementCopyActionNames(e, &names)
    let name = (names as? [String] ?? []).first { $0 == action || $0.contains("Name:\(action)") } ?? action
    print("press \(args[2]) [\(text(e, "AXRole"))]: \(AXUIElementPerformAction(e, name as CFString).rawValue == 0 ? "ok" : "FAILED")")
case "frame":
    guard let e = find(args[1], args[2]) else { print("0 0 0 0"); exit(1) }
    let r = rect(e); print(Int(r.minX), Int(r.minY), Int(r.width), Int(r.height))
case "windows":
    let pid = app(args[1])?.processIdentifier ?? -1
    for i in CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]] ?? [] where i[kCGWindowOwnerPID as String] as? pid_t == pid {
        let b = CGRect(dictionaryRepresentation: i[kCGWindowBounds as String] as! NSDictionary)!
        print("layer \(i[kCGWindowLayer as String]!): \(Int(b.minX)) \(Int(b.minY)) \(Int(b.width)) \(Int(b.height))")
    }
case "front": print(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none")
case "policy": print(app(args[1]).map { "\($0.activationPolicy.rawValue)" } ?? "not running")
case "source":
    // A window that offers a file, as the Finder does.
    NSApplication.shared.setActivationPolicy(.accessory)
    let w = NSWindow(contentRect: NSRect(x: 60, y: 200, width: 64, height: 64), styleMask: .borderless, backing: .buffered, defer: false)
    w.contentView = Source(); w.level = .floating; w.backgroundColor = .orange; w.orderFrontRegardless()
    DispatchQueue.main.asyncAfter(deadline: .now() + 20) { print("no drag"); exit(1) }
    NSApp.run()
case "layers":
    for i in CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]] ?? [] where (i[kCGWindowLayer as String] as? Int ?? 0) > 0 {
        let b = CGRect(dictionaryRepresentation: i[kCGWindowBounds as String] as! NSDictionary)!
        print("  \(i[kCGWindowOwnerName as String] ?? "?") layer \(i[kCGWindowLayer as String]!): \(Int(b.minX)) \(Int(b.minY)) \(Int(b.width)) \(Int(b.height))")
    }
case "status":
    let bar = value(root(args[1]), "AXExtrasMenuBar"); print("extras bar: \(bar != nil)")
    if let bar { for k in kids(bar as! AXUIElement) { print("status item \(label(k)) \(rect(k))"); if args.count > 2 { print("press \(AXUIElementPerformAction(k, "AXPress" as CFString).rawValue)") } } }
case "menu":
    guard let bar = value(root(args[1]), "AXExtrasMenuBar"), let k = kids(bar as! AXUIElement).first else { print("no status item"); exit(1) }
    _ = walk(k) { e, d in print(String(repeating: "  ", count: d) + text(e, "AXRole") + " \"\(label(e))\" \(text(e, "AXMenuItemMarkChar"))" + ((value(e, "AXEnabled") as? Bool) == false ? " off" : "")); return false }
case "choose":
    guard let bar = value(root(args[1]), "AXExtrasMenuBar") else { print("no status item"); exit(1) }
    let hit = walk(bar as! AXUIElement) { e, _ in guard text(e, "AXRole") == "AXMenuItem", label(e).contains(args[2]) else { return false }; print("choose \(args[2]): \(AXUIElementPerformAction(e, "AXPress" as CFString).rawValue)"); return true }
    if !hit { print("NOT FOUND \(args[2])") }
case "click": let p = CGPoint(x: n[0], y: n[1]); post(.mouseMoved, p); nap(0.1); post(.leftMouseDown, p); nap(0.08); post(.leftMouseUp, p)
case "drag":
    let a = CGPoint(x: n[0], y: n[1]), b = CGPoint(x: n[2], y: n[3])
    post(.mouseMoved, a); nap(0.3); post(.leftMouseDown, a); nap(0.6)
    for i in 1...40 { let t = Double(i) / 40; post(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)); nap(0.025); if i == 20, args.count > 5 { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", args[5]]; try? p.run(); p.waitUntilExit() } }
    nap(0.5); post(.leftMouseUp, b)
case "type": for c in args[1] { var u = Array(String(c).utf16); for down in [true, false] { let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)!; e.flags = []; e.keyboardSetUnicodeString(stringLength: u.count, unicodeString: &u); e.post(tap: .cghidEventTap); nap(0.02) } }
case "key": for down in [true, false] { let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(n[0]), keyDown: down)!; e.flags = args.count > 2 ? (args[2] == "cmd" ? .maskCommand : .maskShift) : []; e.post(tap: .cghidEventTap); nap(0.05) }
default: print("?")
}
