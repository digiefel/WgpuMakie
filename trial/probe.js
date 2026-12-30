// Times the section with the line of ten million points: at each stop, the webpage scrolls a little back and forth, so that every frame is a new one.
(() => {
  const say = x => (window.webkit?.messageHandlers?.log ? webkit.messageHandlers.log.postMessage(String(x)) : console.log(String(x)))
  addEventListener('error', e => say('ERROR ' + e.message)); addEventListener('unhandledrejection', e => say('REJECTED ' + e.reason))
  if (!navigator.gpu) return say('END no WebGPU')
  const submit = GPUQueue.prototype.submit
  let gpu = [], last = 0
  GPUQueue.prototype.submit = function (x) { const t = performance.now(); submit.call(this, x); this.onSubmittedWorkDone().then(() => { const end = performance.now(); gpu.push(end - Math.max(t, last)); last = end }) }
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
    for (const share of (window.STOPS ?? [0.2, 0.35, 0.5, 0.6, 0.66, 0.7, 0.74, 0.78, 0.82, 0.86, 0.95])) {
      scrollTo(0, top + share * way)
      await wait(1500)
      gpu = []
      const gaps = []
      let before = await frame()
      for (const end = before + (window.LONG ?? 2500), start = before; before < end;) { scrollTo(0, top + share * way + 6 * Math.sin((before - start) / 150)); const now = await frame(); gaps.push(now - before); before = now }
      say(`${count.textContent} points in view: time between frames median ${at(gaps, 0.5)}, slowest tenth ${at(gaps, 0.9)}; graphics card per command list median ${at(gpu, 0.5)}, slowest tenth ${at(gpu, 0.9)}; lists per frame ${(gpu.length / gaps.length).toFixed(1)}`)
    }
    say('END')
  })
})()
