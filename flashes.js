// Does the brightness of the wind tunnel jump from one frame to the next? Measures the mean brightness of each frame that the demo draws, on the graphics card.
// Open demos/wind-tunnel/?file=<marker>-<count> with it. It prints, for each situation, how much the brightness changes from frame to frame, and the largest flashes:
// a flash is a frame that differs from the mean of the frame before and the one after.
(() => {
  const say = x => (window.webkit?.messageHandlers?.log ? webkit.messageHandlers.log.postMessage(String(x)) : console.log(String(x)))
  addEventListener('error', e => say('ERROR ' + e.message)); addEventListener('unhandledrejection', e => say('ERROR ' + e.reason))
  Element.prototype.setPointerCapture = () => {}
  const TILE = 16, configure = GPUCanvasContext.prototype.configure, image = GPUCanvasContext.prototype.getCurrentTexture, submit = GPUQueue.prototype.submit
  let device, texture, frames, steps = 0, pipeline, pipelineOf
  GPUCanvasContext.prototype.configure = function (c) { device = c.device; return configure.call(this, { ...c, usage: (c.usage ?? 16) | GPUTextureUsage.TEXTURE_BINDING }) }
  GPUCanvasContext.prototype.getCurrentTexture = function () { return (texture = image.call(this)) }
  const run = GPUComputePassEncoder.prototype.dispatchWorkgroups
  // The step that moves the points: 64 points in each group.
  GPUComputePassEncoder.prototype.dispatchWorkgroups = function (x, y = 1, z = 1) { if (x * y * 64 >= 1e6 && x === 1024) steps++; run.call(this, x, y, z) }
  GPUQueue.prototype.submit = function (x) {
    submit.call(this, x)
    if (!texture) return
    const t = texture; texture = undefined
    // The viewer can submit several times for one frame. Read when it has drawn all of it, or this measures an older image that the browser uses again.
    queueMicrotask(() => read(this, t))
  }
  function read(queue, t) {
    if (!frames) { steps = 0; return }
    if (pipelineOf !== device) {
      pipelineOf = device
      pipeline = device.createComputePipeline({ layout: 'auto', compute: { entryPoint: 'main', module: device.createShaderModule({ code: `
        @group(0) @binding(0) var image: texture_2d<f32>;
        @group(0) @binding(1) var<storage, read_write> sums: array<f32>;
        @compute @workgroup_size(1) fn main(@builtin(global_invocation_id) id: vec3u) {
          let size = textureDimensions(image); let wide = (size.x + ${TILE - 1}u) / ${TILE}u; var sum = 0.0;
          for (var y = 0u; y < ${TILE}u; y++) { for (var x = 0u; x < ${TILE}u; x++) {
            let at = id.xy * ${TILE}u + vec2u(x, y);
            if (all(at < size)) { sum += dot(textureLoad(image, at, 0).rgb, vec3f(0.2126, 0.7152, 0.0722)); }
          } }
          sums[id.y * wide + id.x] = sum;
        }` }) } })
    }
    const wide = Math.ceil(t.width / TILE), high = Math.ceil(t.height / TILE), size = 4 * wide * high
    const sums = device.createBuffer({ size, usage: GPUBufferUsage.STORAGE | GPUBufferUsage.COPY_SRC }), answer = device.createBuffer({ size, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ })
    const encoder = device.createCommandEncoder(), pass = encoder.beginComputePass()
    pass.setPipeline(pipeline)
    pass.setBindGroup(0, device.createBindGroup({ layout: pipeline.getBindGroupLayout(0), entries: [{ binding: 0, resource: t.createView() }, { binding: 1, resource: { buffer: sums } }] }))
    run.call(pass, wide, high); pass.end(); encoder.copyBufferToBuffer(sums, 0, answer, 0, size)
    submit.call(queue, [encoder.finish()])
    const own = { at: performance.now(), steps, wide, high, pixels: t.width * t.height }, list = frames
    steps = 0; list.push(own)
    answer.mapAsync(GPUMapMode.READ).then(() => { own.tiles = new Float32Array(answer.getMappedRange().slice(0)); answer.destroy(); sums.destroy(); own.mean = own.tiles.reduce((a, b) => a + b, 0) / own.pixels * 255 })
  }
  const wait = ms => new Promise(done => setTimeout(done, ms))
  async function measure(what, seconds, act = () => {}) {
    const list = (frames = []), start = performance.now()
    while (performance.now() - start < 1000 * seconds) { act((performance.now() - start) / 1000); await new Promise(requestAnimationFrame) }
    frames = undefined; await wait(500)
    const all = list.filter(f => f.tiles), b = all.map(f => f.mean), jumps = b.slice(1).map((v, i) => Math.abs(v - b[i])).sort((x, y) => x - y)
    const flash = all.map((f, i) => i && i < all.length - 1 && all[i - 1].wide === f.wide && all[i + 1].wide === f.wide ? { i, by: f.mean - (b[i - 1] + b[i + 1]) / 2 } : { i, by: 0 }).sort((x, y) => Math.abs(y.by) - Math.abs(x.by))
    const counts = {}; for (const f of all) counts[f.steps] = (counts[f.steps] ?? 0) + 1
    say('PART ' + what + ': ' + JSON.stringify({ frames: all.length, canvas: all[0] && `${all[0].pixels} pixels`, brightness: [Math.min(...b), Math.max(...b)].map(v => +v.toFixed(2)), medianChange: +(jumps[jumps.length >> 1] ?? 0).toFixed(3), largestChange: +(jumps.at(-1) ?? 0).toFixed(3), stepsInAFrame: counts }))
    for (const { i, by } of flash.slice(0, 4)) {
      const { wide, high, tiles } = all[i], before = all[i - 1]?.tiles
      // How the change is spread over the picture: 8 parts from left to right, 4 from the top to the bottom.
      const parts = Array.from({ length: 4 }, (_, r) => Array.from({ length: 8 }, (_, c) => { let s = 0, n = 0; for (let y = Math.floor(r * high / 4); y < Math.floor((r + 1) * high / 4); y++) for (let x = Math.floor(c * wide / 8); x < Math.floor((c + 1) * wide / 8); x++) { s += tiles[y * wide + x] - (before?.[y * wide + x] ?? 0); n += TILE * TILE } return +(255 * s / n).toFixed(1) }))
      say(`PART   flash of ${by.toFixed(3)} in frame ${i} at ${((all[i].at - start) / 1000).toFixed(2)} s, steps ${all.slice(Math.max(0, i - 2), i + 3).map(f => f.steps)}, brightness ${b.slice(Math.max(0, i - 2), i + 3).map(v => v.toFixed(2))}, change by place ${JSON.stringify(parts)}`)
    }
  }
  addEventListener('load', async () => {
    const stage = document.querySelector('#wind'), file = new URLSearchParams(location.search).get('file')
    while (!stage.classList.contains('ready')) await wait(50)
    const send = (type, x, y) => stage.dispatchEvent(new PointerEvent(type, { bubbles: true, isPrimary: true, pointerId: 1, pointerType: 'mouse', button: type === 'pointermove' ? -1 : 0, clientX: x, clientY: y }))
    await measure(`${file} from the start`, 6); await wait(8000)
    await measure(`${file} after 15 s`, 8)
    const { left, top, width, height } = stage.getBoundingClientRect(), x = left + width / 5, y = top + height / 2
    send('pointerdown', x, y); await measure(`${file} while the cylinder is dragged`, 4, t => send('pointermove', x + 120 * Math.sin(2 * t), y + 90 * Math.sin(3 * t))); send('pointerup', x, y)
    const main = document.querySelector('main')
    await measure(`${file} while the window changes its width`, 4, t => { main.style.width = `${Math.round(innerWidth - 200 - 200 * Math.sin(2 * t))}px` }); main.style.width = ''
    say('END')
  })
})()
