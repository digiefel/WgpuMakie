// Measures every frame of a webpage of the WgpuMakie website while it scrolls, while each figure is dragged and while each demo runs.
// One line per part: [what, seconds, frames of the webpage, frames that came at least one refresh of 120 Hz late, longest gap in ms,
//                     frames that a figure drew, frames that the graphics card finished, slowest tenth of them from submit to finish in ms]
(() => {
  const say = x => (window.webkit?.messageHandlers?.log ? webkit.messageHandlers.log.postMessage(String(x)) : console.log(String(x)))
  addEventListener('error', e => say('ERROR ' + e.message)); addEventListener('unhandledrejection', e => say('REJECTED ' + e.reason))
  // A pointer that this script invents can't be captured.
  Element.prototype.setPointerCapture = () => {}; Element.prototype.releasePointerCapture = () => {}
  const parts = new Map()
  let part, last, drawn = false, shaders = 0
  const into = name => { if (!parts.has(name)) parts.set(name, { gaps: [], drawn: 0, took: [], shaders: 0 }); part = parts.get(name); last = performance.now() }
  if (window.GPUDevice) {
    for (const kind of ['createRenderPipelineAsync', 'createComputePipelineAsync', 'createRenderPipeline', 'createComputePipeline']) {
      const make = GPUDevice.prototype[kind]
      GPUDevice.prototype[kind] = function (d) { if (part) part.shaders++; return make.call(this, d) }
    }
    const image = GPUCanvasContext.prototype.getCurrentTexture, submit = GPUQueue.prototype.submit
    GPUCanvasContext.prototype.getCurrentTexture = function () { drawn = true; return image.call(this) }
    GPUQueue.prototype.submit = function (x) {
      submit.call(this, x)
      if (!drawn || !part) return
      drawn = false
      const own = part, start = performance.now()
      own.drawn++
      this.onSubmittedWorkDone().then(() => own.took.push(performance.now() - start))
    }
  }
  const tick = () => { const now = performance.now(); if (part && last !== undefined) part.gaps.push(now - last); last = now; requestAnimationFrame(tick) }
  requestAnimationFrame(tick)
  const wait = ms => new Promise(done => setTimeout(done, ms)), frame = () => new Promise(requestAnimationFrame), sum = list => list.reduce((a, b) => a + b, 0)
  const pace = window.PACE ?? 1 // a smaller number makes a shorter test
  /** Call `step(seconds)` at each frame for some seconds, and count these frames for `name`. */
  async function during(name, seconds, step = () => {}) {
    into(name)
    const start = performance.now()
    for (let t = 0; t < seconds * pace; t = (performance.now() - start) / 1000) { step(t / pace); await frame() }
    part = undefined
  }
  const send = (el, type, x, y) => el.dispatchEvent(new PointerEvent(type, { bubbles: true, cancelable: true, isPrimary: true, pointerId: 1, pointerType: 'mouse', button: type === 'pointermove' ? -1 : 0, buttons: 1, clientX: x, clientY: y }))
  /** Move the mouse over what lies at the middle of `box`, with its button down or up. */
  async function move(name, box, seconds, isDown) {
    const { left, top, width, height } = box.getBoundingClientRect(), x = left + width * 0.55, y = Math.min(Math.max(top + height / 2, 60), innerHeight - 60), el = document.elementFromPoint(x, y)
    if (!el) return
    if (isDown) send(el, 'pointerdown', x, y)
    await during(name, seconds, t => send(el, 'pointermove', x + 180 * Math.sin(4 * t), y + 60 * Math.sin(2.7 * t)))
    if (isDown) send(el, 'pointerup', x, y)
  }
  const set = (input, value) => { input.value = value; for (const type of ['input', 'change']) input.dispatchEvent(new Event(type, { bubbles: true })) }
  function report() {
    for (const [name, { gaps, drawn, took, shaders }] of parts) {
      took.sort((a, b) => a - b)
      say('PART ' + JSON.stringify([name, +(sum(gaps) / 1000).toFixed(2), gaps.length, gaps.filter(gap => gap > 12.5).length, +Math.max(0, ...gaps).toFixed(1), drawn, took.length, +(took[Math.floor(took.length * 0.9)] ?? 0).toFixed(1), shaders]))
    }
  }
  async function home() {
    await during('opening, first 8 s', 8)
    const root = document.documentElement
    while (!root.classList.contains('loaded')) await wait(100)
    root.style.setProperty('scroll-snap-type', 'none', 'important'); root.style.setProperty('scroll-behavior', 'auto', 'important')
    const sections = [...document.querySelectorAll('main section, footer')], far = () => root.scrollHeight - innerHeight
    const nameAt = () => { const at = sections.findLast(el => el.getBoundingClientRect().top < innerHeight / 2); return at?.id || 'footer' }
    async function scroll(way, from, to) {
      const start = performance.now(), seconds = Math.abs(to - from) / innerHeight * 1.2 * pace
      for (let t = 0; t < 1; t = (performance.now() - start) / 1000 / seconds) {
        scrollTo(0, from + (to - from) * t)
        const name = `${way}, ${nameAt()}`
        if (part !== parts.get(name) || !part) { const before = last; into(name); last = before }
        await frame()
      }
      part = undefined
    }
    // The website ends at the stop of each transition of the stars until its play button is pressed.
    const stars = document.querySelector('#stars'), play = document.querySelector('.player .play')
    for (let k = 1; k < 12 && root.classList.contains('stops') && play; k++) {
      play.click(); into(`0 transition ${k} of the stars`)
      for (const start = performance.now(); stars.classList.contains('plays') && performance.now() - start < 30000;) await frame()
      part = undefined; await wait(300)
    }
    say(`webpage ${(root.scrollHeight / innerHeight).toFixed(1)} windows high`)
    await scroll('1 first way down', scrollY, far()); await wait(1500)
    await scroll('2 way up', far(), 0); await wait(1500)
    await scroll('3 second way down', 0, far()); await wait(1000)
    // At every half window of the whole webpage: rest, then drag what is in the middle of the window.
    for (let y = 0; y <= far(); y += innerHeight / 2) {
      scrollTo(0, y); await wait(700)
      const name = nameAt(), section = document.getElementById(name), box = section?.querySelector('.stage, .grid')
      await during(`4 rest, ${name}`, 0.5)
      if (box) await move(`5 drag, ${name}, ${Math.round(100 * (y - section.offsetTop) / section.offsetHeight)} %`, box, 1.2, true)
    }
    const stage = document.querySelector('#show'), sliders = stage.querySelectorAll('.controls input')
    scrollTo(0, stage.offsetTop + stage.offsetHeight - innerHeight); await wait(2500)
    await move(`6 pointer over the blob, ${sliders[0].value} markers`, stage.querySelector('.stage'), 3, false)
    set(sliders[0], sliders[0].max); await wait(500)
    await move(`6 pointer over the blob, ${sliders[0].value} markers`, stage.querySelector('.stage'), 3, false)
    set(sliders[1], sliders[1].max); await wait(500)
    await move(`6 pointer over the blob, ${sliders[0].value} markers, largest size`, stage.querySelector('.stage'), 3, false)
    document.querySelector('#flat').scrollIntoView(); await wait(1000)
    for (const button of document.querySelectorAll('.themes button')) { button.click(); await during(`7 theme ${button.value}`, 1.2) }
    document.querySelector('#demos').scrollIntoView(); await wait(1500)
    const next = document.querySelectorAll('.turns button')[1]
    for (let k = 0; k < document.querySelectorAll('.demo').length; k++) { await during(`8 gallery, card ${document.querySelector('.demo.now b')?.textContent}`, 2); next.click() }
  }
  async function demo() {
    const name = location.pathname.split('/').filter(Boolean).at(-1)
    await during(`${name}: opening`, 4)
    const play = document.querySelector('[data-play]'), next = document.querySelector('[data-next]')
    if (play) {
      play.click()
      const line = document.querySelector('.timeline'), length = Number(line.ariaValueMax || line.getAttribute('aria-valuemax')) || 60
      await during(`${name}: plays all ${Math.round(length)} s`, length)
      return
    }
    if (next) for (let k = 0; k < 12 && !next.disabled; k++) { next.click(); await during(`${name}: each step`, 1.5) }
    const stage = document.querySelector('.stage'), radios = [...document.querySelectorAll('input[type=radio]')], ranges = [...document.querySelectorAll('input[type=range]')]
    const act = async what => { await during(`${name}: ${what}, rest`, 2); await move(`${name}: ${what}, pointer`, stage, 2, false); await move(`${name}: ${what}, drag`, stage, 2, true) }
    if (!radios.length) await act('as it opens')
    for (const radio of radios) { radio.click(); await wait(3000 * pace); await act(radio.parentElement.textContent.trim()) }
    for (const [k, range] of ranges.entries()) { const before = range.value; for (const end of ['min', 'max']) { set(range, range[end]); await wait(300); await move(`${name}: slider ${k + 1} at its ${end}, drag`, stage, 1.5, true) } set(range, before) }
  }
  addEventListener('load', async () => {
    say(`window ${innerWidth} x ${innerHeight} at ${devicePixelRatio} pixels, ${document.visibilityState}, ${navigator.userAgent}`)
    if (!await navigator.gpu?.requestAdapter()) return say('END no WebGPU')
    try { await (location.pathname.includes('/demos/') ? demo() : home()) } catch (e) { say('FAILED ' + e.stack) }
    await wait(300); report(); say('END')
  })
})()
