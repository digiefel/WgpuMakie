// Open a web page in WebKit without a window, until this program is stopped: swift webkit.swift <address>
import WebKit

// Print why a page does not load.
class Failures: NSObject, WKNavigationDelegate {
  func webView(_ web: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { stop("The page failed: \(error)") }
  func webView(_ web: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { stop("The page did not load: \(error)") }
  func webViewWebContentProcessDidTerminate(_ web: WKWebView) { stop("The process of the page ended") }
}
func stop(_ reason: String) { print(reason); exit(1) }

setvbuf(stdout, nil, _IONBF, 0)
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let settings = WKWebViewConfiguration(), failures = Failures()
// By default, WebKit suspends a page that is in no window.
settings.preferences.inactiveSchedulingPolicy = .none
let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: settings)
web.navigationDelegate = failures
web.load(URLRequest(url: URL(string: CommandLine.arguments[1])!))
// A page that never answers is a failure.
DispatchQueue.main.asyncAfter(deadline: .now() + 300) { stop("The page gave no results in 5 minutes") }
app.run()
