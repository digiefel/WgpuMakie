// When does macOS count a window as covered by another one? Prints the answer for several places of the upper window.
import AppKit
let app = NSApplication.shared
app.setActivationPolicy(.regular)
app.finishLaunching()
func window(_ r: NSRect) -> NSWindow {
    let w = NSWindow(contentRect: r, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    w.contentView!.wantsLayer = true
    w.contentView!.layer!.backgroundColor = NSColor.white.cgColor
    w.makeKeyAndOrderFront(nil)
    return w
}
func wait(_ s: Double) {
    let end = Date(timeIntervalSinceNow: s)
    while Date() < end {
        if let e = app.nextEvent(matching: .any, until: Date(timeIntervalSinceNow: 0.05), inMode: .default, dequeue: true) { app.sendEvent(e) }
    }
}
print("screen", NSScreen.main?.frame ?? .zero)
let low = window(NSRect(x: 200, y: 200, width: 360, height: 280))
wait(2)
print("alone: visible", low.occlusionState.contains(.visible))
for active in [false, true] {
    if active { app.activate(ignoringOtherApps: true) }
    for (name, r) in [("same top left corner", NSRect(x: 200, y: -120, width: 700, height: 600)),
                      ("same frame", NSRect(x: 200, y: 200, width: 360, height: 280)),
                      ("30 points larger on each side", NSRect(x: 170, y: 170, width: 420, height: 340)),
                      ("beside", NSRect(x: 600, y: 200, width: 300, height: 280))] {
        let top = window(r)
        wait(3)
        print("active \(active), \(name): lower at \(low.frame), upper at \(top.frame), lower visible \(low.occlusionState.contains(.visible)), app active \(app.isActive)")
        top.close()
        wait(1)
    }
}
