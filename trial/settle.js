// Does the line lie on its grid lines once everything is at rest? After steps as in probe.js, the page says 'PICTURE rest', 'PICTURE woken' (after one more frame was asked for) and 'PICTURE again', and rests 4 s after each, for a snapshot.
// Before each it says the last 16 events with their times: a frame's commands given to the graphics card, these commands done, and the axis drawn.
(() => {
  const say = x => (window.webkit?.messageHandlers?.log ? webkit.messageHandlers.log.postMessage(String(x)) : console.log(String(x)))
  const log = [], note = x => log.push(`${Math.round(performance.now())} ${x}`), wait = ms => new Promise(done => setTimeout(done, ms)), frame = () => new Promise(requestAnimationFrame)
  const submit = GPUQueue.prototype.submit, clear = CanvasRenderingContext2D.prototype.clearRect
  let n = 0, open = 0
  GPUQueue.prototype.submit = function (x) { const k = ++n; open++; note('submit ' + k); submit.call(this, x); this.onSubmittedWorkDone().then(() => { open--; note('done ' + k) }) }
  CanvasRenderingContext2D.prototype.clearRect = function (...a) { note('axis'); clear.apply(this, a) }
  addEventListener('load', async () => {
    await wait(1000)
    const section = document.querySelector('#line'), stage = section.querySelector('.stage')
    document.documentElement.style.scrollSnapType = 'none'; document.documentElement.style.scrollBehavior = 'auto'
    const top = section.getBoundingClientRect().top + scrollY, way = section.offsetHeight - innerHeight
    scrollTo(0, top + 10)
    while (!stage.classList.contains('ready')) await wait(300)
    const rest = async () => { for (let still = 0, seen = 0; still < 60; still = log.length === seen && open === 0 ? still + 1 : 0) { seen = log.length; await frame() } }
    for (let round = 1; round <= 3; round++) {
      scrollTo(0, top + 0.6 * way); await rest()
      for (let k = 0; k < 8; k++) { scrollTo(0, top + 0.78 * way + (k % 2 ? 6 : -6)); await wait(k < 7 ? 300 : 0) }
      for (const [name, act] of [['rest', () => {}], ['woken', () => dispatchEvent(new Event('scroll'))], ['again', () => dispatchEvent(new Event('scroll'))]]) {
        act(); await rest(); say(log.slice(-16).join(' | ')); say(`PICTURE ${round} ${name}`); await wait(4000)
      }
    }
    say('END')
  })
})()
