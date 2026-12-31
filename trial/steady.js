// How many frames per second the line of ten million points gets while the webpage scrolls all the time, and which computations take the time.
// Each stop runs for `SECONDS`. A frame counts when the viewer asks for the canvas's next image. At last it leaves out one computation after another: the frames are then wrong, only the times count.
(() => {
  const say = x => (window.webkit?.messageHandlers?.log ? webkit.messageHandlers.log.postMessage(String(x)) : console.log(String(x)))
  addEventListener('error', e => say('ERROR ' + e.message))
  let drawn = 0, finished = [], list = [], number = 0, passes = 0, log = [], skip = new Set(), isLogging = false
  const image = GPUCanvasContext.prototype.getCurrentTexture, submit = GPUQueue.prototype.submit, dispatch = GPUComputePassEncoder.prototype.dispatchWorkgroups, render = GPUCommandEncoder.prototype.beginRenderPass, encoder = GPUDevice.prototype.createCommandEncoder
  GPUDevice.prototype.createCommandEncoder = function (...a) { number = 0; list = []; return encoder.apply(this, a) }
  GPUCanvasContext.prototype.getCurrentTexture = function () { drawn++; return image.call(this) }
  GPUComputePassEncoder.prototype.dispatchWorkgroups = function (x, y = 1, z = 1) { number++; list.push(`${number}: ${x} ${y} ${z}`); if (!skip.has(number)) dispatch.call(this, x, y, z) }
  GPUCommandEncoder.prototype.beginRenderPass = function (d) { list.push('render'); return render.call(this, d) }
  GPUQueue.prototype.submit = function (x) { if (isLogging && list.length) log.push(list.join(' | ')); submit.call(this, x) }
  const wait = ms => new Promise(done => setTimeout(done, ms)), frame = () => new Promise(requestAnimationFrame)
  addEventListener('load', async () => {
    await wait(1000)
    const section = document.querySelector('#line'), stage = section.querySelector('.stage'), count = section.querySelector('output')
    document.documentElement.style.scrollSnapType = 'none'; document.documentElement.style.scrollBehavior = 'auto'
    const top = section.getBoundingClientRect().top + scrollY, way = section.offsetHeight - innerHeight
    scrollTo(0, top + 10)
    while (!stage.classList.contains('ready')) await wait(300)
    const run = async (share, seconds) => {
      scrollTo(0, top + share * way); await wait(1500)
      const start = performance.now(), before = drawn
      let frames = 0, k = 0
      while (performance.now() - start < 1000 * seconds) { scrollTo(0, top + share * way + 40 * Math.sin(k++ / 20)); frames++; await frame() }
      return [(drawn - before) / seconds, frames / seconds].map(x => x.toFixed(1))
    }
    for (const share of window.STOPS ?? [0.02, 0.5, 0.66, 0.74, 0.78, 0.82]) {
      const [fps, most] = await run(share, window.SECONDS ?? 3)
      say(`${count.textContent} points in view: ${fps} frames per second, and the browser offered ${most}`)
    }
    isLogging = true; await run(0.78, 0.5); isLogging = false
    say('one frame with markers: ' + log.sort((a, b) => b.length - a.length)[0]); say('one frame without y limits: ' + log.at(-1))
    // The computations after the first drawing belong to the markers, and the four before it choose the points of the line.
    const longest = log[0].split(' | '), first = longest.slice(0, longest.indexOf('render')).length + 1, names = ['farthest', 'test', 'list_count', 'list_add', 'sort_count', 'sort_add', 'sort_place']
    const parts = { nothing: [], ...Object.fromEntries(names.map((name, i) => [name, [first + i]])), 'all for markers': names.map((_, i) => first + i), 'choosing the points of the line': [4, 3, 2, 1].map(k => first - k) }
    if (window.PARTS !== false) for (const [name, some] of Object.entries(parts)) { skip = new Set(some); say(`without ${name}: ${(await run(0.78, window.SECONDS ?? 3))[0]} frames per second`) }
    say('END')
  })
})()
