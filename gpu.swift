import WebKit
let app = NSApplication.shared; app.setActivationPolicy(.prohibited)
setvbuf(stdout, nil, _IONBF, 0)
class D: NSObject, WKNavigationDelegate { var done: (() -> Void)?; func webView(_ w: WKWebView, didFinish n: WKNavigation!) { done?() }; func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { print(e); done?() } }
let js = "const a = navigator.gpu ? await navigator.gpu.requestAdapter() : null; return [isSecureContext, !!navigator.gpu, !!a, a ? a.info.vendor + ' ' + a.info.architecture : '', navigator.userAgent].join(' | ')"
@MainActor func run() async {
  for at in [CommandLine.arguments[1], "http://localhost:8123/index.html", "http://127.0.0.1:8123/index.html"] {
    for flag in [false, true] {
      let conf = WKWebViewConfiguration()
      if flag { for f in (WKPreferences.value(forKey: "_features") as? [NSObject] ?? []) { let k = f.value(forKey: "key") as? String ?? ""; if k.contains("WebGPU") { print("feature", k); conf.preferences.perform(Selector(("_setEnabled:forFeature:")), with: true, with: f) } } }
      let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 300, height: 300), configuration: conf), d = D(); web.navigationDelegate = d
      await withCheckedContinuation { c in d.done = { d.done = nil; c.resume() }; if at.hasPrefix("http") { web.load(URLRequest(url: URL(string: at)!)) } else { let file = URL(fileURLWithPath: at); web.loadFileURL(file, allowingReadAccessTo: file.deletingLastPathComponent()) } }
      do { print(at, flag, try await web.callAsyncJavaScript(js, contentWorld: .page) ?? "nothing") } catch { print(at, flag, "error", error) }
    }
  }
  exit(0)
}
Task { await run() }
app.run()
