// Open a webpage in Safari's engine, in a window outside every screen, and print what it compiles and how long its frames take:
//   swiftc -O measure.swift -o measure && ./measure <address> <seconds> <scroll: 0 or 1> [script to run first]
import WebKit

final class Log: NSObject, WKScriptMessageHandler {
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        print(m.body); fflush(stdout)
        if let s = m.body as? String, s.hasPrefix("END") { exit(0) }
    }
}
let seconds = Double(CommandLine.arguments[2])!, scrolls = CommandLine.arguments[3] == "1"
let probe = """
(() => {
  const say = x => webkit.messageHandlers.log.postMessage(typeof x === 'string' ? x : JSON.stringify(x)), now = () => Math.round(performance.now())
  addEventListener('error', e => say('ERROR ' + e.message)); addEventListener('unhandledrejection', e => say('REJECTED ' + e.reason))
  const error = console.error; console.error = (...x) => { say('CONSOLE ' + x.join(' ')); error(...x) }
  if (!navigator.gpu) return say('END no WebGPU')
  const D = GPUDevice.prototype, module = D.createShaderModule, sizes = new WeakMap(), log = [], modules = []
  D.createShaderModule = function (d) { const t = performance.now(), m = module.call(this, d); modules.push(performance.now() - t); sizes.set(m, d.code.length); return m }
  let open = 0
  for (const kind of ['createRenderPipelineAsync', 'createComputePipelineAsync']) {
    const f = D[kind]
    D[kind] = async function (d) { const t = now(); open++; const p = f.call(this, d), blocked = now() - t; try { return await p } finally { open--; log.push([t, now() - t, blocked, kind[6], sizes.get((d.vertex ?? d.compute).module)]) } }
  }
  let submits = 0; const submit = GPUQueue.prototype.submit; GPUQueue.prototype.submit = function (x) { submits++; return submit.call(this, x) }
  const marks = []; new MutationObserver(l => l.forEach(m => /ready|drawn/.test(m.target.className) && marks.push([now(), m.target.closest('section')?.id]))).observe(document, { subtree: true, attributes: true, attributeFilter: ['class'] })
  const frames = []; const tick = t => { frames.push(performance.now()); requestAnimationFrame(tick) }; requestAnimationFrame(tick)
  addEventListener('load', () => say('load event ' + now()))
  if (\(scrolls)) setTimeout(() => {
    document.documentElement.style.scrollSnapType = 'none'
    const begin = performance.now(), far = document.documentElement.scrollHeight - innerHeight
    const go = () => { const part = Math.min(1, (performance.now() - begin) / 40000); scrollTo({ top: far * part, behavior: 'instant' }); if (part < 1) requestAnimationFrame(go); else say('scrolled down at ' + now()) }
    go()
  }, 5000)
  setTimeout(() => {
    say('visible: ' + document.visibilityState + ', window ' + innerWidth + ' x ' + innerHeight + ' x ' + devicePixelRatio)
    say('sections ready [ms, section]: ' + JSON.stringify(marks))
    say('shaders done ' + log.length + ', unfinished ' + open + ', modules took ms in all ' + Math.round(modules.reduce((a, b) => a + b, 0)) + ', longest ' + Math.round(Math.max(...modules)))
    say('shaders [start, ms, ms that JavaScript stood still, C compute or R render, characters]: ' + JSON.stringify(log))
    const gaps = frames.map((t, i) => [Math.round(frames[i - 1] ?? 0), Math.round(t - (frames[i - 1] ?? 0))]).filter(([, d]) => d > 50)
    say('frames ' + frames.length + ', submits ' + submits + ', gaps over 50 ms [start, ms]: ' + JSON.stringify(gaps))
    const rate = []; for (const t of frames) rate[Math.floor(t / 1000)] = (rate[Math.floor(t / 1000)] ?? 0) + 1
    say('FPS in each second: ' + Array.from(rate, x => x ?? 0).join(' '))
    say('files ' + performance.getEntriesByType('resource').length + ', last arrived ' + Math.round(Math.max(...performance.getEntriesByType('resource').map(e => e.responseEnd))))
    say('END')
  }, \(seconds) * 1000)
})()
"""
let salt = CommandLine.arguments.count > 4 ? try! String(contentsOfFile: CommandLine.arguments[4], encoding: .utf8) : ""
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let settings = WKWebViewConfiguration(), log = Log()
settings.websiteDataStore = .nonPersistent()
settings.userContentController.add(log, name: "log")
settings.userContentController.addUserScript(WKUserScript(source: salt, injectionTime: .atDocumentStart, forMainFrameOnly: true))
settings.userContentController.addUserScript(WKUserScript(source: probe, injectionTime: .atDocumentStart, forMainFrameOnly: true))
let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1400, height: 900), configuration: settings)
let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 1400, height: 900), styleMask: [.borderless], backing: .buffered, defer: false)
window.contentView = web
let quiet = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
if web.responds(to: quiet) {
    typealias Set = @convention(c) (AnyObject, Selector, Bool) -> Void
    unsafeBitCast(web.method(for: quiet), to: Set.self)(web, quiet, false)
}
window.orderBack(nil)
web.load(URLRequest(url: URL(string: CommandLine.arguments[1])!))
DispatchQueue.main.asyncAfter(deadline: .now() + seconds + 60) { print("END: no answer from the webpage, its JavaScript stands still"); exit(1) }
app.run()
