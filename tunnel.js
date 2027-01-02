// Where the time of a frame of the wind tunnel goes. Open demos/wind-tunnel/?count=4M with it. It leaves out one computation or the drawing at a time, and prints
// how many frames the graphics card finishes in a second. The frames are then wrong, only the times count.
(() => {
  const say = x => (window.webkit?.messageHandlers?.log ? webkit.messageHandlers.log.postMessage(String(x)) : console.log(String(x)))
  addEventListener('error', e => say('ERROR ' + e.message))
  const numbers = new Map(), sizes = new Map(), skip = new Set(), C = GPUComputePassEncoder.prototype, R = GPURenderPassEncoder.prototype
  let now, finished = 0, drawn = false, noDraw = false, calls = new Map()
  const use = C.setPipeline, run = C.dispatchWorkgroups, indirect = C.dispatchWorkgroupsIndirect
  C.setPipeline = function (p) { if (!numbers.has(p)) numbers.set(p, numbers.size + 1); now = numbers.get(p); return use.call(this, p) }
  C.dispatchWorkgroups = function (x, y = 1, z = 1) { calls.set(now, (calls.get(now) ?? 0) + 1); sizes.set(now, `${x} x ${y} x ${z}`); if (!skip.has(now)) run.call(this, x, y, z) }
  C.dispatchWorkgroupsIndirect = function (...a) { calls.set(now, (calls.get(now) ?? 0) + 1); sizes.set(now, 'as many as the card says'); if (!skip.has(now)) indirect.apply(this, a) }
  for (const name of ['draw', 'drawIndexed', 'drawIndirect', 'drawIndexedIndirect']) { const f = R[name]; R[name] = function (...a) { if (!noDraw) f.apply(this, a) } }
  const make = GPUDevice.prototype.createComputePipelineAsync, labels = new WeakMap()
  GPUDevice.prototype.createComputePipelineAsync = async function (d) { const p = await make.call(this, d); labels.set(p, d.compute.entryPoint ?? d.label); return p }
  const image = GPUCanvasContext.prototype.getCurrentTexture, submit = GPUQueue.prototype.submit
  GPUCanvasContext.prototype.getCurrentTexture = function () { drawn = true; return image.call(this) }
  GPUQueue.prototype.submit = function (x) { submit.call(this, x); if (drawn) { drawn = false; this.onSubmittedWorkDone().then(() => finished++) } }
  const wait = ms => new Promise(done => setTimeout(done, ms))
  async function rate(what) { await wait(700); calls = new Map(); finished = 0; const t = performance.now(); await wait(2000); const s = (performance.now() - t) / 1000, n = Math.max(finished, 1); say(`PART ${what}: ${(n / s).toFixed(1)} frames a second, ${(1000 * s / n).toFixed(1)} ms for each`); return [n, calls] }
  addEventListener('load', async () => {
    while (!document.querySelector('.stage.ready')) await wait(200)
    await wait(3000)
    const [n, all] = await rate('everything')
    for (const [p, k] of numbers) if (all.get(k)) say(`PART computation ${k} (${labels.get(p) ?? '?'}): ${(all.get(k) / n).toFixed(1)} times a frame, groups ${sizes.get(k)}`)
    const ran = [...all.keys()]
    if (!location.search.includes('quick')) for (const k of ran) { skip.add(k); await rate(`without computation ${k}`); skip.delete(k) }
    noDraw = true; await rate('without drawing'); for (const k of ran) skip.add(k)
    await rate('nothing'); noDraw = false; await rate('only drawing')
    say('END')
  })
})()
