// The page `pipeline`: the plots to choose from, and the way of the chosen ones through WgpuMakie's drawing code. `figures.jl` draws the pictures and saves the
// frames of each plot, `frame.js` puts the chosen plots together, and `check.mjs` compares that with WgpuMakie when the website is built.
import { H, N, W, drawn, edges, empty, hasFxaa, hasGbaa, layerOf, order, smooth, unpack } from './frame.js'
const $ = i => document.getElementById(i),
  FOLDER = '../figures/pipeline/'
const file = await fetch(FOLDER + 'plots.bin')
const D = unpack(new Uint8Array(await new Response(file.body.pipeThrough(new DecompressionStream('gzip'))).arrayBuffer()), 6 * N)
const many = n => (n >= 1e6 ? n / 1e6 + 'M' : n.toLocaleString('en')),
  { LARGE_LINE, FEWEST_NEAREST_FIRST, LARGE, LARGE_SHORT, MANY_BALLS } = D.limits
const FEW = ['fewer', `from ${many(LARGE_LINE)} points: leave out points that hardly change the line`, 'thinning.wgsl'],
  SEE = ['newest', `from ${many(FEWEST_NEAREST_FIRST)} points: leave out what lies under so many others that it can’t be seen`, 'newest.wgsl'],
  HIDE = ['hide', `from ${many(LARGE)} or ${many(LARGE_SHORT)} markers: leave out what lies under others and can’t be seen`, 'hidden.wgsl']
// Makie calls, the shader that draws them, and the plots to click: key, label, code, text on large plots, pass in 3D.
const TREE = [
  [
    [['lines!', 'linesegments!']],
    'lines.wgsl',
    [
      ['lines', 'opaque', 'lines!(ax, x, y)', FEW, 0],
      ['seelines', 'see-through', 'lines!(ax, x, y; alpha = 0.5)', SEE, 1],
    ],
  ],
  [
    [['text!'], ['scatter!']],
    'shapes.wgsl',
    [
      ['text', 'text', 'text!(ax, x, y; text = "a")', null, 1],
      ['scatter', 'opaque', 'scatter!(ax, x, y)', HIDE, 0],
      ['seescatter', 'see-through', 'scatter!(ax, x, y; alpha = 0.5)', SEE, 1],
    ],
  ],
  [
    [],
    'pixels.wgsl',
    [
      [
        'fast',
        'Fast- Pixel()',
        'scatter!(ax, x, y; marker = FastPixel())',
        ['pixels', 'with any number: note which marker each pixel shows, then color all pixels at once', 'pixels.wgsl'],
        0,
      ],
    ],
  ],
  [
    [
      ['mesh!', 'surface!'],
      ['poly!', 'band!'],
      ['heatmap!', 'image!'],
    ],
    'triangles.wgsl',
    [
      ['mesh', 'opaque', 'mesh!(ax, points, faces)', null, 0],
      ['seemesh', 'see-through', 'mesh!(ax, points, faces; alpha = 0.5)', null, 1],
      ['sum', 'transpar- ency', 'mesh!(ax, points, faces; alpha = 0.5, transparency = true)', null, 2],
      ['heatmap', 'heatmap', 'heatmap!(ax, x, y, values)', null, 0],
    ],
  ],
  [
    [['meshscatter!']],
    'meshes.wgsl',
    [
      [
        'meshscatter',
        'opaque',
        'meshscatter!(ax, x, y)',
        ['balls', `from ${many(MANY_BALLS)} small spheres: each pixel finds where it sees the sphere`, 'meshes.wgsl'],
        0,
      ],
    ],
  ],
  [[['voxels!']], 'voxels.wgsl', [['voxels', 'opaque', 'voxels!(ax, values)', null, 0]]],
  [[['volume!']], 'volume.wgsl', [['volume', 'see-through', 'volume!(ax, x, y, z, values)', null, 1]]],
]
// From the back to the front.
const RANK = D.plots,
  ONLY3 = ['voxels', 'volume']
const LEAF = {}
for (const g of TREE) for (const l of g[2]) LEAF[l[0]] = { code: l[2], call: l[2].split('(')[0], shader: g[1], large: l[3], label: l[1] }
const given = location.hash
    .slice(1)
    .split(',')
    .filter(n => RANK.includes(n)),
  chosen = new Set(given.length ? given : ['mesh', 'lines', 'scatter'])
// In which order draw_groups! draws the plots of a pass.
const ROUND = (pass, d) =>
  ({
    OPAQUE_PASS: 'back to front',
    HIDING_PASS: d == 2 ? 'front to back' : 'nearest stays',
    MIXING_PASS: 'back to front',
    SEE_THROUGH_PASS: 'farthest first',
    TRANSPARENCY_PASS: 'together.wgsl',
  })[pass]
const icon = n =>
  `<i class="pic" style="background-image:url(${FOLDER}icons.png);background-size:${RANK.length * 100}% 100%;background-position:${(RANK.indexOf(n) / (RANK.length - 1)) * 100}% 0"></i>`
const line = '<u></u>',
  tip = '<u></u><svg viewBox="0 0 12 12"><path d="M5 1L10 6L5 11"/></svg>',
  op = (t, w = '') => `<div class="op ${w}">${t ? line + `<b class="mono">${t}</b>` : ''}${tip}</div>`
// The pictures: each canvas is painted after the page has its new content.
let paints = []
const tile = (paint, text, mark = '') => {
  paints.push(paint)
  return `<div class="tile ${mark}"><canvas data-i="${paints.length - 1}" width="${4 * W}" height="${4 * H}"></canvas>${text}</div>`
}
const pixels = rgb => c => {
  for (let i = 0; i < N; i++) {
    c.fillStyle = `rgb(${rgb(i).map(Math.round)})`
    c.fillRect((i % W) * 4, Math.floor(i / W) * 4, 4, 4)
  }
}
const color = a => pixels(i => [a[3 * i], a[3 * i + 1], a[3 * i + 2]])
const alpha = f => c => {
  pixels(i => (f.alpha[i] == 255 ? [242, 212, 107] : f.alpha[i] > 0 && f.alpha[i] <= 242 ? [11, 87, 201] : [217, 220, 227]))(c)
  c.fillStyle = '#fff'
  for (let i = 0; i < N; i++) {
    const e = edges(f.alpha[i])
    if (!e.exist) continue
    const x = (i % W) * 4,
      y = Math.floor(i / W) * 4
    for (const o of [2 - 4 * e.before, 2 + 4 * e.after])
      if (o > -1 && o < 4.5) e.flat ? c.fillRect(x, y + Math.min(Math.max(o - 0.5, 0), 3), 4, 1) : c.fillRect(x + Math.min(Math.max(o - 0.5, 0), 3), y, 1, 4)
  }
}
const samples = four => c =>
  four.forEach((a, q) => {
    for (let i = 0; i < N; i++) {
      c.fillStyle = `rgb(${a[3 * i]},${a[3 * i + 1]},${a[3 * i + 2]})`
      c.fillRect((i % W) * 4 + 2 * (q % 2), Math.floor(i / W) * 4 + 2 * (q >> 1), 2, 2)
    }
  })
// What each step does to a few pieces: all of them, those that are left out, and those that are drawn. A sphere and a `FastPixel()` marker are only drawn in another way.
const IDEA = ['hide', 'newest-scatter', 'newest-lines', 'fewer', 'balls', 'pixels'],
  ALL = { balls: ['many triangles', '', 'one rectangle each'], pixels: ['markers', 'number of the marker at each pixel', 'one rectangle colors all'] }
const sketch = what =>
  (ALL[what] || ['all', 'left out', 'drawn'])
    .map(
      (t, c) =>
        t &&
        `<div class="count"><i class="pic" style="background-image:url(${FOLDER}pieces.png);background-size:300% 600%;background-position:${50 * c}% ${20 * IDEA.indexOf(what)}%"></i><small>${t}</small></div>`,
    )
    .filter(x => x)
const get = (n, k, d) => layerOf(D.part(`${d} ${n} ${k}`))
const frames = (names, d, k) => {
  let f = empty()
  return order(names, d, k).map(([n, pass]) => ({
    n,
    pass,
    keeps: pass != 'OPAQUE_PASS' && pass != 'HIDING_PASS',
    frame: (f = drawn(f, get(n, k, d), RANK.indexOf(n), n, pass, d)),
  }))
}
// What gbaa makes the shader of a plot do with its edge: blend it with the frame right away, or write the distance to it into the alpha, for smooth.wgsl.
// A part of a color at a pixel that is full or empty without gbaa comes from the first, and the codes of `edges` from the second.
const gbaa = (n, d) => {
  const on = get(n, 'gbaa', d),
    off = get(n, 'none', d),
    some = of => {
      for (let i = 0; i < N; i++) if (of(i)) return true
    }
  return some(i => edges(on.alpha[i]).exist) ? 'saves' : some(i => on.opacity[i] != off.opacity[i]) ? 'mixes' : ''
}
const same = (a, b) => {
  let n = 0
  for (let i = 0; i < a.length; i++) n += Math.abs(a[i] - b[i]) > 6
  return n < 4
}
// Whether smooth.wgsl finds the same in two alphas.
const alike = (a, b) => {
  const kind = x => (x == 255 ? 1 : x == 254 ? 2 : x > 0 ? 3 : 0)
  let n = 0
  for (let i = 0; i < N; i++) n += kind(a[i]) != kind(b[i])
  return n < 4
}
// The questions at which the ways part, each with the answer of a way. The first one that keeps equal ways together is asked.
const ASKS = [
  ['axis?', w => w.d + 'D', ['3D', '2D']],
  ['gbaa?', w => (hasGbaa(w.k) ? 'yes' : 'no'), ['no', 'yes']],
  ['2D and gbaa?', w => (w.d == 2 && hasGbaa(w.k) ? 'yes' : 'no'), ['no', 'yes']],
  ['fxaa?', w => (hasFxaa(w.k) ? 'yes' : 'no'), ['no', 'yes']],
]
// What activate! has when the user sets nothing.
const USUAL = Object.fromEntries(Object.entries(D.defaults).map(([name, on]) => [name + '?', on ? 'yes' : 'no']))
// Groups of equal ways as a tree of questions with two answers each.
const ask = groups => {
  if (groups.length == 1) return { ways: groups[0] }
  for (const [text, of, answers] of ASKS) {
    const sides = answers.map(a => groups.filter(g => g.every(w => of(w) == a)))
    if (sides.every(x => x.length) && sides[0].length + sides[1].length == groups.length) return { text, answers: answers.map((a, i) => [a, ask(sides[i])]) }
  }
  return { text: 'axis?', answers: groups.map(g => [[...new Set(g.map(w => w.d + 'D'))].join(', '), { ways: g }]) }
}
const deep = q => (q.ways ? 0 : 1 + Math.max(...q.answers.map(a => deep(a[1]))))
// One flow for both axes and all settings. Ways stay together as long as their frames look the same.
let links = []
function flow(dims, of) {
  links = []
  const all = [],
    out = [],
    bar = []
  let row = 0,
    id = 0
  for (const k of ['none', 'fxaa', 'gbaa', 'both']) for (const d of [3, 2]) if (dims.includes(d)) all.push({ d, k, steps: frames(of(d), d, k) })
  for (const w of all) {
    w.end = w.steps.at(-1).frame
    w.runs = of(w.d).some(n => D.smooths[`${w.d} ${n}`].includes(w.k))
  }
  const most = Math.max(...all.map(w => w.steps.length)),
    group = (ways, alike) => {
      const g = []
      for (const w of ways) {
        const q = g.find(q => alike(q[0], w))
        q ? q.push(w) : g.push([w])
      }
      return g
    }
  // First the tree: what is asked before each step, and how many questions stand before it at most.
  const asks = Array(most + 1).fill(0),
    grow = (ways, i) => {
      const over = i == ways[0].steps.length,
        at = over ? most : i,
        q = ask(
          over
            ? group(ways, (a, b) => a.runs == b.runs && (!a.runs || alike(a.end.alpha, b.end.alpha)))
            : group(ways, (a, b) => a.steps[i].n == b.steps[i].n && same(a.steps[i].frame.color, b.steps[i].frame.color)),
        )
      asks[at] = Math.max(asks[at], deep(q))
      const on = q => {
        if (!q.ways) q.answers.forEach(a => on(a[1]))
        else if (!over) q.next = grow(q.ways, i + 1)
      }
      on(q)
      return { q, i, at, over }
    }
  const tree = grow(all, 0)
  // Then the columns: msaa? with its answer, and for each step its questions with their answers and its picture.
  const col = []
  let c = 2
  for (let i = 0; i <= most; i++) {
    c += 2 * asks[i]
    col.push(c)
    c++
  }
  const box = (html, c, cls = '', r = row) => {
    const i = 'n' + id++
    out.push(`<div id="${i}" class="${cls}" style="grid-area:${2 * r + 3}/${c + 1}">${html}</div>`)
    return i
  }
  const question = (text, c) => box(`<b class="mono">${text}</b>`, c, 'asks'),
    answer = (text, t, c) => box(`<span>${text}${USUAL[t] == text ? '<small>default</small>' : ''}</span>`, c, 'says')
  const place = ({ q, i, at, over }, from) => {
    const walk = (q, from, c) => {
      if (!q.ways) {
        const me = question(q.text, c)
        links.push([from, me])
        q.answers.forEach(([a, next], n) => {
          if (n) row++
          const says = answer(a, q.text, c + 1)
          links.push([me, says])
          walk(next, says, c + 2)
        })
        return
      }
      const w = q.ways[0]
      if (over) {
        if (!w.runs) {
          links.push([from, box('<span>shown as it is</span>', col[most], 'goes'), 'tip'])
          return
        }
        const a = box(tile(alpha(w.end), 'alpha'), col[most]),
          z = box(tile(color(smooth(w.end)), 'screen'), col[most] + 2)
        bar.push(row)
        links.push([from, a, 'tip'], [a, 'smooth', 'tip'], ['smooth', z, 'tip'])
        return
      }
      const s = w.steps[i],
        n = s.n,
        gb = q.ways.filter(w => hasGbaa(w.k)),
        now = gb.length == q.ways.length && gbaa(n, w.d) == 'mixes',
        later = !now && gb.some(w => gbaa(n, w.d) == 'saves')
      const passes = [2, 3]
        .map(d => [d, q.ways.find(w => w.d == d)?.steps[i].pass])
        .filter(p => p[1])
        .map(([d, p]) => `${d}D: ${p}, ${ROUND(p, d)}`)
        .join('\n')
      out.push(
        `<div class="top" title="${passes}" style="grid-area:${2 * row + 2}/${col[at] + 1}"><div class="chip mono">${icon(n)}<span><b>${LEAF[n].call}</b><br>${LEAF[n].shader}</span></div></div>`,
      )
      const me = box(
        tile(
          color(s.frame.color),
          now ? '<b class="mixes">gbaa: blends edge now</b>' : later ? '<b class="saves">gbaa: edge distance</b>' : '',
          now ? 'mixes' : '',
        ),
        col[at],
      )
      links.push([from, me, 'tip'])
      place(q.next, me)
    }
    walk(q, from, col[at] - 2 * deep(q))
  }
  const first = question('msaa?', 0),
    no = answer('no', 'msaa?', 1)
  links.push([first, no])
  place(tree, no)
  // With msaa, the same steps have four samples in each pixel.
  row++
  const yes = answer('yes', 'msaa?', 1)
  links.push([first, yes])
  const four = dims.map(d => ({ d, at: [1, 2, 3, 4].map(q => frames(of(d), d, 'sample ' + q).at(-1).frame.color) }))
  for (const q of four) q.mean = q.at[0].map((_, i) => (q.at[0][i] + q.at[1][i] + q.at[2][i] + q.at[3][i]) / 4)
  const ends = group(four.reverse(), (a, b) => same(a.mean, b.mean)),
    show = (q, from) => {
      const a = box(tile(samples(q[0].at), '4 samples per pixel'), col[most]),
        f = box('<b class="mono">resolve</b>', col[most] + 1, 'does'),
        z = box(tile(color(q[0].mean), 'screen'), col[most] + 2)
      links.push([from, a, 'tip'], [a, f], [f, z, 'tip'])
    }
  if (ends.length == 1) show(ends[0], yes)
  else {
    const c = asks[most] ? col[most] - 2 : 2,
      me = question('axis?', c)
    links.push([yes, me])
    ends.forEach((q, n) => {
      if (n) row++
      const says = answer(q[0].d + 'D', 'axis?', c + 1)
      links.push([me, says])
      show(q, says)
    })
  }
  // All of them go through the same smooth.wgsl.
  if (bar.length)
    out.push(`<div id="smooth" style="grid-area:${2 * bar[0] + 3}/${col[most] + 2}/${2 * bar.at(-1) + 4}"><b class="mono">smooth.wgsl</b>blends edges</div>`)
  const cut = col[most] - 2 * asks[most] + 1
  return (
    `<div class="stretch" style="grid-column:1/${cut}"><b class="mono">draw_groups!</b></div><div class="stretch" style="grid-column:${cut}/${col[most] + 4}"><b class="mono">smooth.wgsl</b> <span id="key">${[
      ['#f2d46b', 'fxaa'],
      ['#0b57c9', 'distance to the edge (gbaa)'],
      ['#d9dce3', 'stays'],
    ]
      .map(([c, t]) => `<span><i style="background:${c}"></i>${t}</span>`)
      .join('')}</span></div>` +
    out.join('') +
    '<svg aria-hidden="true"></svg>'
  )
}
// The lines between the parts of the flow, from where the parts are.
function join() {
  const o = $('flow').getBoundingClientRect(),
    svg = $('flow').querySelector('svg')
  if (!svg) return
  const at = i => {
    const e = $(i),
      b = (i == 'smooth' ? e : e.querySelector('canvas') || e.querySelector('span,b') || e).getBoundingClientRect()
    return { l: (b.left - o.left) / zoom, r: (b.right - o.left) / zoom, y: (b.top + b.height / 2 - o.top) / zoom, b: (b.bottom - o.top) / zoom }
  }
  svg.innerHTML = links
    .map(([a, b, tip]) => {
      const p = at(a),
        q = at(b)
      if (a == 'smooth') p.y = q.y
      if (b == 'smooth') q.y = p.y
      const x = q.l - 3,
        far = Math.abs(p.y - q.y) > 3,
        m = (p.l + p.r) / 2
      // An answer that lies lower leaves its question at the bottom.
      return `<path d="${far ? `M${m} ${p.b + 2}V${q.y}` : `M${p.r + 2} ${q.y}`}H${x}${tip ? `M${x - 8} ${q.y - 6}L${x} ${q.y}L${x - 8} ${q.y + 6}` : ''}"/>`
    })
    .join('')
}
function draw() {
  paints = []
  $('tree').innerHTML =
    `<div class="side"><div>Makie call</div><div></div><div>Shader</div><div></div><div>Plot</div><div></div></div>` +
    TREE.map(
      ([calls, shader, leaves]) =>
        `<div class="group"><div class="calls mono">${calls.map(c => `<div>${c.map(x => `<span>${x}</span>`).join('')}</div>`).join('')}</div><div class="shader mono"><span>${shader}</span></div><div class="leaves">${leaves.map(l => `<button class="leaf" id="k-${l[0]}" data-key="${l[0]}" aria-pressed="${chosen.has(l[0])}" aria-label="${LEAF[l[0]].call} ${l[1]}"><span>${l[1]}</span>${icon(l[0])}<em>${ONLY3.includes(l[0]) ? 'only 3D' : ''}</em></button>`).join('')}</div></div>`,
    ).join('')
  const names = RANK.filter(n => chosen.has(n)),
    flat = names.filter(n => !ONLY3.includes(n)),
    dims = flat.length ? [2, 3] : [3],
    of = d => (d == 2 ? flat : names)
  $('sheet').hidden = !names.length
  if (!names.length) return wires()
  const large = names.filter(n => LEAF[n].large)
  $('large').innerHTML = large.length
    ? `<h2>Large plots<small>first take one more step</small></h2><div class="pairs">${large
        .map(n => {
          const l = LEAF[n].large,
            p = sketch(l[0] == 'newest' ? 'newest-' + (n == 'seelines' ? 'lines' : 'scatter') : l[0])
          return `<div class="pair"><p><code>${LEAF[n].call}</code> ${l[1]}</p><div class="row">${p[0]}${op(l[2])}${p.slice(1).join('<span class="gap"></span>')}</div></div>`
        })
        .join('')}</div>`
    : ''
  $('dist').hidden = !names.some(n => n == 'lines' || n == 'scatter')
  $('flow').innerHTML = flow(dims, of)
  document.querySelectorAll('canvas').forEach(e => paints[e.dataset.i](e.getContext('2d')))
  wires()
  fits ? fit() : join()
}
function wires() {
  const o = $('main').getBoundingClientRect(),
    R = e => {
      const r = e.getBoundingClientRect()
      return { x: r.left - o.left, y: r.top - o.top, w: r.width, h: r.height, cx: r.left - o.left + r.width / 2, b: r.bottom - o.top, r: r.right - o.left }
    }
  const grey = [],
    blue = [],
    curve = (x, y, X, Y) => {
      const m = (y + Y) / 2
      return `M${x} ${y}C${x} ${m} ${X} ${m} ${X} ${Y}`
    },
    tip = (x, y) => `M${x - 5} ${y - 6}L${x} ${y}L${x + 5} ${y - 6}`
  const list = [...document.querySelectorAll('.group')],
    on = n => chosen.has(n),
    push = (b, p) => (b ? blue : grey).push(p),
    calls = t => [...document.querySelectorAll('.calls>div')].find(c => c.textContent.includes(t))
  TREE.forEach((t, i) => {
    const g = list[i],
      s = R(g.querySelector('.shader span')),
      keys = t[2].map(l => l[0]),
      from = (c, b) => {
        const q = R(c)
        push(b, curve(q.cx, q.b + 2, s.cx, s.y - 2))
      }
    // FastPixel() goes from the same scatter! to a shader of its own.
    if (!t[0].length) from(calls('scatter!'), on('fast'))
    g.querySelectorAll('.calls>div').forEach(c =>
      from(
        c,
        keys.some(k => on(k) && c.textContent.includes(LEAF[k].call)),
      ),
    )
    g.querySelectorAll('.leaf').forEach(l => {
      const range = document.createRange()
      range.selectNodeContents(l.firstChild)
      push(on(l.dataset.key), curve(s.cx, s.b + 1, R(l).cx, R(range).y - 1))
    })
  })
  $('wires').innerHTML = grey.map(d => `<path d="${d}"/>`).join('') + blue.map(d => `<path class="go" d="${d}"/>`).join('')
}
// The address has the chosen plots, so that a link opens the page with them.
const keep = () => history.replaceState(null, '', '#' + RANK.filter(n => chosen.has(n)).join(','))
const pick = names => {
  chosen.clear()
  names.forEach(n => chosen.add(n))
  keep()
  draw()
}
$('tree').onclick = e => {
  const b = e.target.closest('button')
  if (!b) return
  const k = b.dataset.key
  chosen.has(k) ? chosen.delete(k) : chosen.add(k)
  keep()
  draw()
  $(b.id).focus({ preventScroll: true })
}
$('all').onclick = () => pick(RANK)
$('none').onclick = () => pick([])
// Scroll, drag and zoom. `fits` holds until the user zooms.
let zoom = 1,
  fits = true
const map = $('map'),
  sheet = $('sheet')
const put = z => {
  zoom = z
  sheet.style.zoom = z
  sheet.style.setProperty('--k', Math.min(Math.max(1, 0.8 / z), 1.9))
  sheet.classList.toggle('far', z < 0.6)
  $('much').textContent = Math.round(z * 100) + '%'
  join()
}
// All steps.
function fit() {
  fits = true
  if (sheet.hidden) return
  let z = 1
  for (let i = 0; i < 4; i++) {
    put(z)
    const a = sheet.getBoundingClientRect(),
      w = Math.max($('flow').offsetWidth, $('extras').scrollWidth),
      b = $('flow').getBoundingClientRect()
    z = Math.min(1, Math.max(0.25, Math.min(map.clientWidth / (w + 64), map.clientHeight / ((b.bottom - a.top) / z + 14))))
  }
  put(z)
  map.scrollTo(0, 0)
}
// What lies under the cursor stays there.
const zoomTo = (z, x = map.clientWidth / 2, y = map.clientHeight / 2) => {
  const m = map.getBoundingClientRect(),
    X = m.left + x,
    Y = m.top + y
  let e = document.elementFromPoint(X, Y)
  if (!e || !sheet.contains(e)) e = sheet
  const o = e.getBoundingClientRect(),
    u = (X - o.left) / o.width,
    v = (Y - o.top) / o.height
  fits = false
  put(Math.min(4, Math.max(0.2, z)))
  const p = e.getBoundingClientRect()
  map.scrollLeft += p.left + u * p.width - X
  map.scrollTop += p.top + v * p.height - Y
}
$('in').onclick = () => zoomTo(zoom * 1.3)
$('out').onclick = () => zoomTo(zoom / 1.3)
$('fit').onclick = fit
map.addEventListener(
  'wheel',
  e => {
    if (!e.ctrlKey && !e.metaKey) return
    e.preventDefault()
    const m = map.getBoundingClientRect()
    zoomTo(zoom * Math.exp(-Math.max(-60, Math.min(60, e.deltaY)) * 0.01), e.clientX - m.left, e.clientY - m.top)
  },
  { passive: false },
)
map.onkeydown = e => {
  if (e.ctrlKey || e.metaKey) return
  if (e.key == '+' || e.key == '=') zoomTo(zoom * 1.3)
  else if (e.key == '-') zoomTo(zoom / 1.3)
  else if (e.key == '0') fit()
}
let held = null
map.onpointerdown = e => {
  if (e.pointerType == 'mouse' && e.button == 0) {
    held = [e.clientX, e.clientY]
    map.setPointerCapture(e.pointerId)
    map.classList.add('held')
  }
}
map.onpointermove = e => {
  if (held) {
    map.scrollBy(held[0] - e.clientX, held[1] - e.clientY)
    held = [e.clientX, e.clientY]
  }
}
map.onpointerup = map.onpointercancel = () => {
  held = null
  map.classList.remove('held')
}
let apart = 0
const gap = t => Math.hypot(t[0].clientX - t[1].clientX, t[0].clientY - t[1].clientY)
map.addEventListener(
  'touchstart',
  e => {
    if (e.touches.length == 2) apart = gap(e.touches) / zoom
  },
  { passive: true },
)
map.addEventListener(
  'touchmove',
  e => {
    if (e.touches.length != 2 || !apart) return
    e.preventDefault()
    const m = map.getBoundingClientRect(),
      t = e.touches
    zoomTo(gap(t) / apart, (t[0].clientX + t[1].clientX) / 2 - m.left, (t[0].clientY + t[1].clientY) / 2 - m.top)
  },
  { passive: false },
)
map.addEventListener('touchend', e => {
  if (e.touches.length < 2) apart = 0
})
if (D.commit) {
  $('commit').textContent = 'drawn with commit ' + D.commit.slice(0, 7)
  $('commit').href = 'https://github.com/digiefel/WgpuMakie/tree/' + D.commit
}
draw()
$('scroll').onscroll = wires
new ResizeObserver(wires).observe($('main'))
new ResizeObserver(() => fits && fit()).observe(map)
document.fonts?.ready.then(wires)
