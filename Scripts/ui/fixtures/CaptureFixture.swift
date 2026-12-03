import AppKit
// A blank window owned by a throwaway process, so the capture helper can be tested against a window that is not the app's.
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let w = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 320, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
w.title = "capture fixture"; w.makeKeyAndOrderFront(nil); app.activate(ignoringOtherApps: true)
DispatchQueue.main.asyncAfter(deadline: .now() + 20) { exit(0) }
app.run()
