// Times the section with the line of ten million points: at each stop, the webpage scrolls a little back and forth, so that every frame is a new one.
(() => {
  const say = x => (window.webkit?.messageHandlers?.log ? webkit.messageHandlers.log.postMessage(String(x)) : console.log(String(x)))
  addEventListener('error', e => say('ERROR ' + e.message)); addEventListener('unhandledrejection', e => say('REJECTED ' + e.reason))
  if (!navigator.gpu) return say('END no WebGPU')
  const submit = GPUQueue.prototype.submit
  let gpu = [], last = 0, open = 0
  GPUQueue.prototype.submit = function (x) { const t = performance.now(); submit.call(this, x); open++; this.onSubmittedWorkDone().then(() => { open--; const end = performance.now(); gpu.push(end - Math.max(t, last)); last = end }) }
  const wait = ms => new Promise(done => setTimeout(done, ms)), frame = () => new Promise(requestAnimationFrame)
  const at = (list, share) => list.length ? [...list].sort((a, b) => a - b)[Math.floor(share * (list.length - 1))].toFixed(1) : '-'
  addEventListener('load', async () => {
    await wait(window.FIRST ?? 1000)
    const section = document.querySelector('#line'), stage = section.querySelector('.stage'), count = section.querySelector('output')
    document.documentElement.style.scrollSnapType = 'none'
    document.documentElement.style.scrollBehavior = 'auto'
    const top = section.getBoundingClientRect().top + scrollY
    scrollTo(0, top + 10)
    for (let k = 0; !stage.classList.contains('ready') && k < 120; k++) await wait(500)
    say(`ready ${stage.classList.contains('ready')}, window ${innerWidth} x ${innerHeight} x ${devicePixelRatio}, section ${Math.round(section.offsetHeight / innerHeight * 100)} % of the window`)
    const way = section.offsetHeight - innerHeight
    // One frame after another, each only when the graphics card has nothing left to do. Of the lists of commands of a step, the longest one draws the frame.
    for (const share of (window.STOPS ?? [0.02, 0.2, 0.5, 0.66, 0.7, 0.72, 0.74, 0.76, 0.78, 0.8, 0.82])) {
      scrollTo(0, top + share * way)
      await wait(1500)
      const times = [], sums = []
      for (let k = 0; k < (window.STEPS ?? 40); k++) {
        gpu = []
        scrollTo(0, top + share * way + (k % 2 ? 6 : -6))
        for (let still = 0, seen = 0; still < 6; still = gpu.length === seen && open === 0 ? still + 1 : 0) { seen = gpu.length; await frame() }
        if (gpu.length) { times.push(Math.max(...gpu)); sums.push(gpu.reduce((a, b) => a + b, 0)) }
      }
      say(`${count.textContent} points in view: ms for a frame on the graphics card, median ${at(times, 0.5)}, fastest tenth ${at(times, 0.1)}, slowest tenth ${at(times, 0.9)}, of ${times.length} frames; all lists of commands of a step together, with those that find the limits of y, median ${at(sums, 0.5)}`)
    }
    say('END')
  })
})()
