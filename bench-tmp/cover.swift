// Covers the whole screen with one ordinary opaque window, like another app in front of the browser.
import AppKit
let app = NSApplication.shared; app.setActivationPolicy(.regular)
let w = NSWindow(contentRect: NSScreen.main!.frame, styleMask: [.borderless], backing: .buffered, defer: false)
w.backgroundColor = .darkGray; w.isOpaque = true; w.level = .normal; w.orderFrontRegardless(); app.activate(ignoringOtherApps: true)
print("covered"); fflush(stdout); app.run()
