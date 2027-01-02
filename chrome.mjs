// The same in Google Chrome with a new, temporary profile: node chrome.mjs <address> <probe.js>. Chrome must run already, with --remote-debugging-port=9333.
import { readFileSync } from 'node:fs'
const [, , address, probe] = process.argv, base = 'http://127.0.0.1:9333'
// A window of its own, behind all others. Start Chrome with --no-startup-window too, or it comes to the front.
const browser = new WebSocket((await (await fetch(`${base}/json/version`)).json()).webSocketDebuggerUrl)
await new Promise(done => browser.addEventListener('open', done))
const targetId = await new Promise(done => {
  browser.addEventListener('message', ({ data }) => { const { id, result } = JSON.parse(data); if (id === 1) done(result.targetId) })
  browser.send(JSON.stringify({ id: 1, method: 'Target.createTarget', params: { url: 'about:blank', newWindow: true, background: true } }))
})
const { webSocketDebuggerUrl } = (await (await fetch(`${base}/json`)).json()).find(({ id }) => id === targetId)
const socket = new WebSocket(webSocketDebuggerUrl), send = (id, method, params = {}) => socket.send(JSON.stringify({ id, method, params }))
await new Promise(done => socket.addEventListener('open', done))
socket.addEventListener('message', ({ data }) => {
  const { method, params } = JSON.parse(data)
  if (method !== 'Runtime.consoleAPICalled') return
  const text = String(params.args[0]?.value)
  if (/^(PART|END|ERROR|REJECTED|FAILED|window|webpage)/.test(text)) console.log(text)
  if (text.startsWith('END')) { send(9, 'Page.close'); setTimeout(() => process.exit(0), 300) }
})
send(1, 'Runtime.enable'); send(2, 'Page.enable'); send(3, 'Page.addScriptToEvaluateOnNewDocument', { source: readFileSync(probe, 'utf8') })
setTimeout(() => send(4, 'Page.navigate', { url: address }), 300)
setTimeout(() => { console.log('END no answer after 600 s'); process.exit(1) }, 600000)
