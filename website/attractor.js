// The live figure of the WgpuMakie page: 120,000 points on the Aizawa attractor. The panel beside it changes the equations,
// the colours and the size of the points; the page computes the points and sends them to WgpuMakie's viewer, as Julia would.
import { makeText } from './opening.js'
import { openFigure, look, color, floats, growing } from './figure.js'

const still = matchMedia('(prefers-reduced-motion: reduce)').matches
const COUNT = 120000,
  OPENING = 2800 // the points, and the time in which the figure draws itself when the page opens, in milliseconds

// The figure shows many short trajectories, each from its own start. A single long one would react far too strongly to `a` and `d`: a
// tiny change of `d` decides whether it fills a sphere or settles on one closed line. In a short time the trajectories can't get
// that far apart, so the shape changes smoothly with `a` and `d`.
const STARTS = 100,
  BEFORE = 2000 // the trajectories, and the steps that each makes before its first point: with more of them the shapes differ more, but change faster
function trajectories(a, d) {
  const b = 0.7,
    c = 0.6,
    e = 0.25,
    f = 0.1,
    points = new Float32Array(3 * COUNT),
    speed = new Float32Array(COUNT)
  const apart = 0.01 * Math.min(3, Math.max(1, 3.3 / d)) // the time between two points: longer where the trajectories are slow, so that the points don't cover one another
  for (let k = 0, n = 0; k < STARTS; k++) {
    let x = 0.3 * Math.cos(2.4 * k),
      y = 0.3 * Math.sin(2.4 * k),
      z = -0.2 + 1.6 * ((k * 0.618034) % 1) // spread evenly around the axis and along it
    for (let i = -BEFORE; i < COUNT / STARTS; i++) {
      const step = i < 0 ? 0.01 : apart
      const dx = (z - b) * x - d * y,
        dy = d * x + (z - b) * y,
        dz = c + a * z - (z * z * z) / 3 - (x * x + y * y) * (1 + e * z) + f * z * x * x * x
      x += step * dx
      y += step * dy
      z += step * dz
      if (i >= 0) {
        points[3 * n] = x
        points[3 * n + 1] = y
        points[3 * n + 2] = z
        speed[n++] = Math.sqrt(dx * dx + dy * dy + dz * dz)
      }
    }
  }
  return [points, speed]
}

export async function attractor(hero) {
  const canvas = hero.querySelector('canvas'),
    panel = hero.querySelector('.panel'),
    note = hero.querySelector('.note')
  const $ = name => panel.querySelector(`[name=${name}]`)
  const text = makeText(hero, performance.now())
  text(Infinity)
  const { ids, colormaps } = await fetch('figs/attractor.json').then(r => r.json())
  const maps = ['lipari', 'managua', 'viridis', 'hawaii']
  let map = maps[0],
    turn = 0.8,
    tilt = 0.18,
    zoom = 1,
    figure = null,
    changed = { points: true, look: true }
  const gradient = name =>
    `linear-gradient(90deg, ${colormaps[name]
      .filter((_, k) => k % 3 === 0)
      .map(c => '#' + c)
      .join(', ')})`
  panel.querySelector('.maps').innerHTML = maps
    .map(
      m =>
        `<button type="button" data-map="${m}" aria-pressed="${m === map}"><i style="background:${gradient(m)}"></i>${m}</button>`
    )
    .join('')

  try {
    figure = await openFigure(canvas, 'figs/attractor.bin')
  } catch (error) {
    if (error.message !== 'no WebGPU') console.error(error)
    note.textContent =
      error.message === 'no WebGPU'
        ? 'This browser has no WebGPU, so this is a picture of the figure.'
        : 'The viewer did not load, so this is a picture of the figure.'
    panel.hidden = true
    hero.classList.add('picture')
    text(performance.now() + 700)
    return
  }
  const scene = figure.scenes.get(ids.scene),
    root = figure.scenes.get(ids.root),
    points = figure.plots.get(ids.points),
    base = { ...points.primitive }
  const dark = () => document.documentElement.dataset.look === 'dark'
  const paint = () => {
    const size = +$('size').value,
      list = dark() ? colormaps[map] : [...colormaps[map]].reverse()
    // The ends of a colormap that are as dark or as light as the ground would not show on it.
    const seen = list.slice(5, 32),
      of = c => [0, 2, 4].map(q => parseInt(c.slice(q, q + 2), 16) / 255).concat(1),
      rgba = new Uint8Array(4 * seen.length)
    seen.forEach((c, k) => rgba.set([0, 2, 4].map(q => parseInt(c.slice(q, q + 2), 16)).concat(255), 4 * k))
    points.primitive.colormap = {
      ...base.colormap,
      rgba: { dtype: 'u8', len: rgba.length, bytes: rgba },
      range: [0.4, 5.8],
      lowclip: of(seen[0]),
      highclip: of(seen.at(-1))
    }
    for (const part of ['quad_scale', 'quad_offset'])
      points.primitive[part] = { ...base[part], value: base[part].value.map(v => (v * size) / 2.6) }
    for (const [name, tone, alpha] of [
      ['floor', '--line', 0.55],
      ['box', '--edge', 1],
      ['corners', '--text', 1]
    ])
      figure.plots.get(ids[name]).primitive.colors = { kind: 'uniform', rgba: color(tone, alpha) }
    root.background = scene.background = color('--ground')
  }
  // The slider for `d` is logarithmic, because the shape changes faster where `d` is small. The figure glides to the values of the sliders.
  const wanted = () => ({ a: +$('a').value, d: 10 ** $('d').value }),
    now = wanted()
  const glide = dt => {
    const to = wanted(),
      k = still ? 1 : 1 - Math.exp(-9 * dt)
    for (const name of ['a', 'd'])
      if (now[name] !== to[name]) {
        now[name] = Math.abs(to[name] - now[name]) < 5e-4 ? to[name] : now[name] + k * (to[name] - now[name])
        changed.points = true
      }
  }
  // The points, a box around them with a square at each corner, and graph paper on the floor under them.
  let shape = null
  const compute = () => {
    const [p, speed] = trajectories(now.a, now.d),
      low = [9, 9, 9],
      high = [-9, -9, -9],
      box = []
    for (let i = 0; i < p.length; i++) {
      const k = i % 3
      if (p[i] < low[k]) low[k] = p[i]
      if (p[i] > high[k]) high[k] = p[i]
    }
    const corners = Array.from({ length: 8 }, (_, c) => low.map((v, k) => ((c >> k) & 1 ? high[k] + 0.06 : v - 0.06)))
    for (let c = 0; c < 8; c++) for (let k = 0; k < 3; k++) if (!((c >> k) & 1)) box.push(...corners[c], ...corners[c | (1 << k)])
    const floor = [],
      z = low[2] - 0.06,
      reach = 2.4,
      step = 0.2
    for (let v = -reach; v < reach + 0.01; v += step) floor.push(v, -reach, z, v, reach, z, -reach, v, z, reach, v, z)
    shape = {
      points: p,
      speed,
      box: Float32Array.from(box),
      corners: Float32Array.from(corners.flat()),
      floor: Float32Array.from(floor)
    }
  }
  // While the page opens (`u` from 0 to 1), the lines grow, the squares appear one after the other, and the trajectory is drawn from its start.
  const part = (u, from, to) => Math.min(1, Math.max(0, (u - from) / (to - from)))
  const draw = u => {
    const set = (name, values) => {
        figure.plots.get(ids[name]).primitive.positions = floats(values)
      },
      count = u < 1 ? Math.max(1, Math.round(COUNT * part(u, 0.2, 1) ** 1.6)) : COUNT
    set('floor', growing(shape.floor, part(u, 0, 0.35)))
    set('box', growing(shape.box, part(u, 0.15, 0.5), 0))
    set('corners', shape.corners.subarray(0, 3 * Math.max(1, Math.ceil(8 * part(u, 0.1, 0.45)))))
    set('points', shape.points.subarray(0, 3 * count))
    points.primitive.colors = { kind: 'per_vertex_scalar', data: floats(shape.speed.subarray(0, count)) }
  }

  // The element .grab is the place of the figure: the stylesheet puts it where the texts and the panel leave room.
  const area = hero.querySelector('.grab')
  let visible = true,
    asked = false,
    last = 0,
    opens = null
  let fingers = new Map(),
    speed = 0.12,
    lift = 0 // the mouse or the fingers that hold the figure, and how fast it turns, in radians per second
  const frame = time => {
    asked = false
    if (!hero.clientWidth) return
    const dt = Math.min(0.05, (time - last) / 1000),
      [w, h] = figure.size,
      messages = []
    last = time
    if (!opens) {
      opens = time
      text(time + 0.7 * OPENING)
    }
    // When the figure is let go, it goes on as fast as it was turned, and slows down.
    if (!fingers.size && !still) {
      turn += speed * dt
      tilt = Math.min(1.5, Math.max(-1.5, tilt + lift * dt))
      const slow = Math.exp(-1.6 * dt)
      speed = 0.12 + (speed - 0.12) * slow
      lift *= slow
    }
    const u = still ? 1 : Math.min(1, (time - opens) / OPENING)
    glide(dt)
    if (changed.points) {
      const start = performance.now()
      compute()
      panel.querySelector('output[for=time]').textContent = `${Math.round(performance.now() - start)} ms`
    }
    if (changed.look) {
      paint()
      root.viewport = [0, 0, w, h]
      messages.push(root)
    }
    if (changed.points || changed.look || changed.opening) {
      draw(u)
      messages.push(...['floor', 'box', 'points', 'corners'].map(name => figure.plots.get(ids[name])))
    }
    changed = { opening: u < 1 }
    const angle = 34,
      far = (1.85 * h) / Math.min(area.clientHeight, area.clientWidth * 1.05) / zoom / Math.tan((angle * Math.PI) / 360),
      across = (2 * area.offsetLeft + area.clientWidth) / w - 1,
      up = 1 - (2 * area.offsetTop + area.clientHeight) / h
    look(
      scene,
      [far * Math.cos(turn) * Math.cos(tilt), far * Math.sin(turn) * Math.cos(tilt), 0.62 + far * Math.sin(tilt)],
      [0, 0, 0.62],
      angle,
      [0, 0, w, h]
    )
    // Move the picture on the screen: add a share of the distance, the fourth row of the matrix, to the first two rows.
    const { projection, projectionview } = scene.camera
    for (let k = 0; k < 4; k++) {
      projectionview[4 * k] += across * projectionview[4 * k + 3]
      projectionview[4 * k + 1] += up * projectionview[4 * k + 3]
    }
    projection[8] -= across
    projection[9] -= up
    messages.push(scene)
    figure.send(messages)
    figure.draw()
    if ((visible && !still) || u < 1) wake()
  }
  const wake = () => {
    if (!asked) {
      asked = true
      requestAnimationFrame(frame)
    }
  }

  // One finger, or the mouse, turns the figure in both directions. Two fingers also change its size.
  const middle = () => {
    const all = [...fingers.values()],
      n = all.length || 1,
      x = all.reduce((s, f) => s + f[0], 0) / n,
      y = all.reduce((s, f) => s + f[1], 0) / n
    return [x, y, all.length > 1 ? Math.hypot(all[0][0] - x, all[0][1] - y) : 0]
  }
  let from = null,
    moved = 0
  const size = by => {
    zoom = Math.min(2.2, Math.max(0.6, zoom * by))
    wake()
  }
  area.onpointerdown = e => {
    area.setPointerCapture(e.pointerId)
    fingers.set(e.pointerId, [e.clientX, e.clientY])
    from = middle()
    speed = lift = 0
    moved = e.timeStamp
  }
  area.onpointermove = e => {
    if (!fingers.has(e.pointerId)) return
    fingers.set(e.pointerId, [e.clientX, e.clientY])
    const to = middle(),
      dx = -(to[0] - from[0]) * 0.007,
      dy = (to[1] - from[1]) * 0.006,
      dt = Math.max(0.004, (e.timeStamp - moved) / 1000)
    moved = e.timeStamp
    turn += dx
    tilt = Math.min(1.5, Math.max(-1.5, tilt + dy))
    if (from[2] && to[2]) size(to[2] / from[2])
    speed += (dx / dt - speed) * 0.3
    lift += (dy / dt - lift) * 0.3
    from = to
    wake()
  }
  area.onpointerup = area.onpointercancel = e => {
    fingers.delete(e.pointerId)
    from = middle()
    if (e.timeStamp - moved > 80) speed = lift = 0
    speed = Math.min(5, Math.max(-5, speed))
    lift = Math.min(3, Math.max(-3, lift))
    wake()
  }
  area.addEventListener(
    'wheel',
    e => {
      if (e.ctrlKey) {
        e.preventDefault()
        size(Math.exp(-e.deltaY * 0.01))
      }
    },
    { passive: false }
  ) // two fingers on a touchpad
  for (const name of ['a', 'd'])
    $(name).oninput = () => {
      panel.querySelector(`output[for=${name}]`).textContent = wanted()[name].toFixed(2)
      wake()
    }
  $('size').oninput = () => {
    panel.querySelector('output[for=size]').textContent = (+$('size').value).toFixed(1)
    changed.look = true
    wake()
  }
  panel.querySelector('.maps').onclick = e => {
    const b = e.target.closest('button')
    if (!b) return
    map = b.dataset.map
    for (const other of b.parentNode.children) other.setAttribute('aria-pressed', other === b)
    changed.look = true
    wake()
  }
  const fit = () => {
    if (!hero.clientWidth) return
    figure.resize(hero.clientWidth, hero.clientHeight)
    changed.look = true
    wake()
  }
  new ResizeObserver(fit).observe(hero)
  fit()
  new IntersectionObserver(([e]) => {
    visible = e.isIntersecting
    wake()
  }).observe(hero)
  addEventListener('themechange', () => {
    changed.look = true
    wake()
  })
  requestAnimationFrame(() => requestAnimationFrame(() => hero.classList.add('live')))
}
