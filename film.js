// node film.js <figure> <effect> <scale> <moments…>: draw the moments in one page, into sheet<effect>_<figure>.png
const { chromium } = require('playwright'), http = require('http'), fs = require('fs'), path = require('path'), { execFileSync } = require('child_process')
const types = { '.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm' }, [figure, effect, scale, ...times] = process.argv.slice(2)
const s = http.createServer((q, r) => { const p = path.join(__dirname, q.url.split('?')[0]); if (!fs.existsSync(p)) return r.writeHead(404).end(); r.writeHead(200, { 'content-type': types[path.extname(p)] ?? 'application/octet-stream' }); fs.createReadStream(p).pipe(r) }).listen(0)
setTimeout(() => { console.log('too slow'); process.exit(1) }, 50000).unref()
;(async () => { const b = await chromium.launch({ args: ['--use-angle=swiftshader', '--enable-features=Vulkan', '--use-vulkan=swiftshader', '--use-webgpu-adapter=swiftshader', '--enable-unsafe-webgpu'] })
  const p = await b.newPage({ viewport: { width: 600, height: 400 }, deviceScaleFactor: +scale }); p.on('console', m => / (Compile|Connect|Read) /.test(m.text()) || console.log(m.text().slice(0, 500))); p.on('pageerror', e => { console.log(e.message); process.exit(1) })
  await p.goto(`http://localhost:${s.address().port}/plot.html?f=${figure}&e=${effect}&t=0`); await p.waitForFunction('window.ready', null, { timeout: 20000 }); const out = []
  for (const t of times) { await p.evaluate(async t => { v.draw(t); await v.done(); await new Promise(r => setTimeout(r, 60)) }, +t); const f = `/tmp/f_${figure}_${effect}_${out.length}.png`; await p.screenshot({ path: f }); out.push(f) }
  execFileSync('montage', [...out, '-tile', '2x', '-geometry', '+4+4', `${__dirname}/sheet${effect}_${figure}.png`]); await b.close(); process.exit() })()
