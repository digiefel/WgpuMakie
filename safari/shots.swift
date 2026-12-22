// Opens pages in WebKit without a window and saves the canvas of each at several moments of its animation.
// swift shots.swift <page.html> ...   writes <page>_<moment>.png next to each page and prints its mean colour.
import WebKit
let app = NSApplication.shared; app.setActivationPolicy(.prohibited)
setvbuf(stdout, nil, _IONBF, 0)
let js = """
for (let i = 0; i < 300 && document.getElementById('measure').disabled; i++) { if (document.getElementById('status').textContent.startsWith('Failed')) break; await new Promise(r => setTimeout(r, 50)) }
const out = [document.getElementById('status').textContent + ' | ' + (document.querySelector('table')?.innerText ?? 'no table').replace(/\\s+/g, ' ')]
const s = document.getElementById('t')
for (const t of [0, 0.1, 0.25, 0.4, 0.5, 0.6, 0.75, 0.9, 1, 0]) {
  const all = [...document.querySelectorAll('canvas')], c = all[all.length - 1], d = document.createElement('canvas'); d.width = c.width; d.height = c.height
  const x = d.getContext('2d'); s.value = t; s.oninput(); x.drawImage(c, 0, 0)
  const p = x.getImageData(0, 0, d.width, d.height).data; let sum = [0, 0, 0, 0]; for (let i = 0; i < p.length; i++) sum[i % 4] += p[i]
  out.push(t + ' ' + sum.map(v => Math.round(v / p.length * 4)).join(',') + ' ' + d.toDataURL('image/png')); await new Promise(r => setTimeout(r, 100))
}
// Every figure with every way of changing the text.
for (const f of ['0', '1']) for (const e of ['0', '1']) {
  const figure = document.getElementById('figure'), effect = document.getElementById('effect')
  if (figure.value !== f) { figure.value = f; figure.onchange(); for (let i = 0; i < 300 && figure.disabled; i++) await new Promise(r => setTimeout(r, 50)) }
  effect.value = e; await effect.onchange()
  for (const t of [0.3, 0.5, 0.7]) {
    const all = [...document.querySelectorAll('canvas')], c = all[all.length - 1], d = document.createElement('canvas'); d.width = c.width; d.height = c.height
    const x = d.getContext('2d'); s.value = t; s.oninput(); x.drawImage(c, 0, 0); out.push('figure' + f + 'effect' + e + 'at' + t + ' - ' + d.toDataURL('image/png')); await new Promise(r => setTimeout(r, 60))
  }
}
// The page has to draw after each of its buttons too.
const shot = name => { const all = [...document.querySelectorAll('canvas')], c = all[all.length - 1], d = document.createElement('canvas'); d.width = c.width; d.height = c.height
  const x = d.getContext('2d'); s.value = 0.6; s.oninput(); x.drawImage(c, 0, 0); out.push(name + ' canvases:' + all.length + ' ' + d.toDataURL('image/png')) }
for (const id of ['measure', 'stream']) { const b = document.getElementById(id); b.click(); for (let i = 0; i < 300 && b.disabled; i++) await new Promise(r => setTimeout(r, 50)); shot(id); out[0] += ' | ' + document.getElementById('status').textContent + ' ' + document.querySelector('table').innerText.replace(/\\s+/g, ' ') }
out.push('end 0 -,' + [...new Set(window.failures)].join(' ## ')); return out
"""
class D: NSObject, WKNavigationDelegate { var done: (() -> Void)?; func webView(_ w: WKWebView, didFinish n: WKNavigation!) { done?() } }
@MainActor func run() async {
  for path in CommandLine.arguments.dropFirst() {
    let url = URL(fileURLWithPath: path), web = WKWebView(frame: NSRect(x: 0, y: 0, width: 700, height: 900)), d = D(); web.navigationDelegate = d
    await withCheckedContinuation { c in d.done = { c.resume() }; web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent()) }
    do {
      let r = try await web.callAsyncJavaScript(js, contentWorld: .page) as? [String] ?? []
      print(url.lastPathComponent, r.first ?? "nothing")
      for (i, line) in r.dropFirst().enumerated() {
        if line.hasPrefix("end") { print("  failures:", line); continue }
        let part = line.split(separator: " "); print("  moment", part[0], "mean colour", part[1])
        if let data = Data(base64Encoded: String(part[2].split(separator: ",")[1])) { try data.write(to: url.deletingPathExtension().appendingPathExtension("\(i)_\(part[0]).png")) }
      }
    } catch { print(url.lastPathComponent, "error", error) }
  }
  exit(0)
}
Task { await run() }
app.run()
