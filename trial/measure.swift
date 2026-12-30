// Opens a webpage in Safari's engine, in a window outside every screen, runs a script in it and prints what it says. It never takes the focus:
//   swiftc -O measure.swift -o measure && ./measure <address> <script> [width height]
import WebKit
final class Log: NSObject, WKScriptMessageHandler {
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        print(m.body); fflush(stdout)
        if let s = m.body as? String, s.hasPrefix("END") { exit(0) }
    }
}
let arguments = CommandLine.arguments, width = arguments.count > 4 ? Double(arguments[3])! : 1512, height = arguments.count > 4 ? Double(arguments[4])! : 860
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let settings = WKWebViewConfiguration(), log = Log()
settings.websiteDataStore = .nonPersistent()
settings.userContentController.add(log, name: "log")
settings.userContentController.addUserScript(WKUserScript(source: try! String(contentsOfFile: arguments[2], encoding: .utf8), injectionTime: .atDocumentStart, forMainFrameOnly: true))
let area = NSRect(x: -20000, y: -20000, width: width, height: height)
let web = WKWebView(frame: NSRect(x: 0, y: 0, width: width, height: height), configuration: settings)
let window = NSWindow(contentRect: area, styleMask: [.borderless], backing: .buffered, defer: false)
window.contentView = web
let quiet = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
if web.responds(to: quiet) {
    typealias Set = @convention(c) (AnyObject, Selector, Bool) -> Void
    unsafeBitCast(web.method(for: quiet), to: Set.self)(web, quiet, false)
}
window.orderBack(nil)
web.load(URLRequest(url: URL(string: arguments[1])!))
DispatchQueue.main.asyncAfter(deadline: .now() + 240) { print("END: no answer after 240 s"); exit(1) }
app.run()
