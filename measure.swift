// Opens a webpage in Safari's engine and prints what probe.js says. The window lies behind all others and never takes the focus.
//   ./measure <address> <probe.js> <"fast", or "safari" for Safari's own limit of about 60 FPS> [seconds before it gives up]
import WebKit
final class Log: NSObject, WKScriptMessageHandler {
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        print(m.body); fflush(stdout)
        if let s = m.body as? String, s.hasPrefix("END") { exit(0) }
    }
}
let arguments = CommandLine.arguments
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let settings = WKWebViewConfiguration(), log = Log()
settings.websiteDataStore = .nonPersistent()
settings.userContentController.add(log, name: "log")
settings.userContentController.addUserScript(WKUserScript(source: try! String(contentsOfFile: arguments[2], encoding: .utf8), injectionTime: .atDocumentStart, forMainFrameOnly: true))
if arguments[3] == "fast" {
    // WebKit's own list of settings. It has no public name.
    let list = WKPreferences.perform(NSSelectorFromString("_features"))?.takeUnretainedValue() as? [NSObject] ?? []
    let limit = list.first { $0.value(forKey: "key") as? String == "PreferPageRenderingUpdatesNear60FPSEnabled" }
    let change = NSSelectorFromString("_setEnabled:forFeature:")
    if let limit, settings.preferences.responds(to: change) {
        typealias Set = @convention(c) (AnyObject, Selector, Bool, AnyObject) -> Void
        unsafeBitCast(settings.preferences.method(for: change), to: Set.self)(settings.preferences, change, false, limit)
        print("Safari's limit of 60 FPS is off")
    } else { print("END the limit of 60 FPS could not be turned off"); exit(1) }
}
let screen = NSScreen.screens.max { $0.maximumFramesPerSecond < $1.maximumFramesPerSecond }!
print("screen \(screen.localizedName), at most \(screen.maximumFramesPerSecond) FPS, scale \(screen.backingScaleFactor)")
let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: min(1512, screen.visibleFrame.width), height: min(860, screen.visibleFrame.height)), styleMask: [.borderless], backing: .buffered, defer: false)
window.setFrameOrigin(screen.visibleFrame.origin)
let web = WKWebView(frame: window.contentLayoutRect, configuration: settings)
window.contentView = web
let quiet = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
if web.responds(to: quiet) {
    typealias Set = @convention(c) (AnyObject, Selector, Bool) -> Void
    unsafeBitCast(web.method(for: quiet), to: Set.self)(web, quiet, false)
}
window.orderBack(nil)
web.load(URLRequest(url: URL(string: arguments[1])!))
let most = arguments.count > 4 ? Double(arguments[4])! : 600
DispatchQueue.main.asyncAfter(deadline: .now() + most) { print("END no answer after \(most) s"); exit(1) }
app.run()
