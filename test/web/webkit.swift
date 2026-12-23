// Open a web page in WebKit without a window, until this program is stopped: swift webkit.swift <address>
import WebKit

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let settings = WKWebViewConfiguration()
// WebKit suspends a page without a window otherwise.
settings.preferences.inactiveSchedulingPolicy = .none
let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: settings)
web.load(URLRequest(url: URL(string: CommandLine.arguments[1])!))
// A page that never answers is a failure.
DispatchQueue.main.asyncAfter(deadline: .now() + 300) { print("The page gave no results in 5 minutes"); exit(1) }
app.run()
