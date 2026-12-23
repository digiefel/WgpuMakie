// Opens check.html in WebKit without a window, prints what it found and saves its pictures as <number>.png.
import WebKit
let app = NSApplication.shared; app.setActivationPolicy(.prohibited)
setvbuf(stdout, nil, _IONBF, 0)
class D: NSObject, WKNavigationDelegate { var done: (() -> Void)?; func webView(_ w: WKWebView, didFinish n: WKNavigation!) { done?() } }
@MainActor func run() async {
  let url = URL(fileURLWithPath: CommandLine.arguments[1]), web = WKWebView(frame: NSRect(x: 0, y: 0, width: 900, height: 900)), d = D(); web.navigationDelegate = d
  await withCheckedContinuation { c in d.done = { c.resume() }; web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent()) }
  do {
    let r = try await web.callAsyncJavaScript("while (!window.report) await new Promise(r => setTimeout(r, 50)); return await window.report", contentWorld: .page) as? [String] ?? ["nothing"]
    var n = 0
    for line in r {
      if line.hasPrefix("PICTURE "), let data = Data(base64Encoded: String(line.split(separator: ",")[1])) { n += 1; try data.write(to: url.deletingLastPathComponent().appendingPathComponent("\(n).png")) } else { print(line) }
    }
  } catch { print("error", error) }
  exit(0)
}
Task { await run() }
app.run()
