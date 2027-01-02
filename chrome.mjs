// The same in Google Chrome with a new, temporary profile: node chrome.mjs <address> <probe.js>. Chrome must run already, with --remote-debugging-port=9333.
import { readFileSync } from 'node:fs'
const [, , address, probe] = process.argv, { webSocketDebuggerUrl } = await (await fetch('http://127.0.0.1:9333/json/new?about:blank', { method: 'PUT' })).json()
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
