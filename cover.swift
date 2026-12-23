// When does macOS count a window as covered by another one? Prints the answer for several places of the upper window.
import AppKit
import Metal
import QuartzCore
let app = NSApplication.shared
app.setActivationPolicy(.regular)
app.finishLaunching()
let device = MTLCreateSystemDefaultDevice()
print("metal device", device?.name ?? "none")
enum Content { case white, noLayer, metalEmpty, metalDrawn }
func window(_ r: NSRect, _ content: Content) -> NSWindow {
    let w = NSWindow(contentRect: r, styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    let v = w.contentView!
    if content == .white { v.wantsLayer = true; v.layer!.backgroundColor = NSColor.white.cgColor }
    if content == .metalEmpty || content == .metalDrawn {
        let l = CAMetalLayer()
        l.device = device
        l.pixelFormat = .bgra8Unorm
        l.drawableSize = r.size
        v.layer = l
        v.wantsLayer = true
        w.makeKeyAndOrderFront(nil)
        if content == .metalDrawn, let q = device?.makeCommandQueue(), let d = l.nextDrawable() {
            let p = MTLRenderPassDescriptor()
            p.colorAttachments[0].texture = d.texture
            p.colorAttachments[0].loadAction = .clear
            p.colorAttachments[0].storeAction = .store
            p.colorAttachments[0].clearColor = MTLClearColor(red: 1, green: 1, blue: 1, alpha: 1)
            let c = q.makeCommandBuffer()!
            c.makeRenderCommandEncoder(descriptor: p)!.endEncoding()
            c.present(d)
            c.commit()
        }
    }
    w.makeKeyAndOrderFront(nil)
    return w
}
func wait(_ s: Double) {
    let end = Date(timeIntervalSinceNow: s)
    while Date() < end {
        if let e = app.nextEvent(matching: .any, until: Date(timeIntervalSinceNow: 0.05), inMode: .default, dequeue: true) { app.sendEvent(e) }
    }
}

for lowContent in [Content.white, .metalDrawn] {
    let low = window(NSRect(x: 200, y: 200, width: 360, height: 280), lowContent)
    wait(2)
    print("alone, \(lowContent): visible", low.occlusionState.contains(.visible))
    for content in [Content.white, .noLayer, .metalEmpty, .metalDrawn] {
        for r in [NSRect(x: 200, y: -120, width: 700, height: 600), NSRect(x: 170, y: 170, width: 420, height: 340)] {
            let top = window(r, content)
            wait(3)
            print("lower \(lowContent), upper \(content) at \(top.frame), opaque \(top.isOpaque): lower visible \(low.occlusionState.contains(.visible))")
            top.close()
            wait(1)
        }
    }
    low.close()
}
