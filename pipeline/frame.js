// Puts the plots of this page together, as the graphics card does: first the draw calls in the order of `draw_groups!`, then `smooth.wgsl`.
// `figures.jl` saves what each plot adds to a frame: its color (times its opacity), its opacity, the alpha that it leaves, and which pixels it draws.
// `check.mjs` compares the result with frames of WgpuMakie, so a change of the order or of `smooth.wgsl` there stops the build of the website.
export const W = 48,
  H = 30,
  N = W * H
const SEES = ['volume', 'seemesh', 'seescatter', 'seelines', 'text'],
  LAST = ['sum'],
  KEEPS = [...SEES, ...LAST]
// The settings of a frame: `none`, `fxaa`, `gbaa`, `both`, or `sample 1` to `sample 4`, the four samples with msaa.
export const hasGbaa = k => k == 'gbaa' || k == 'both',
  hasFxaa = k => k == 'fxaa' || k == 'both'
// The plots in the order in which draw_groups! draws them, each with the name of its pass.
export function order(names, d, k) {
  // With gbaa, lines! in 2D mixes its edges with what is behind it, which has to be there already.
  const mixes = n => SEES.includes(n) || (n == 'lines' && hasGbaa(k))
  const rest = names.filter(n => !LAST.includes(n)),
    last = names.filter(n => LAST.includes(n)).map(n => [n, 'TRANSPARENCY_PASS']),
    put = (p, l) => l.map(n => [n, p])
  if (d == 3)
    return [
      ...put(
        'HIDING_PASS',
        rest.filter(n => !SEES.includes(n)),
      ),
      ...put(
        'SEE_THROUGH_PASS',
        rest.filter(n => SEES.includes(n)),
      ),
      ...last,
    ]
  if (names.includes('fast')) return [...put('HIDING_PASS', rest.filter(n => !mixes(n)).reverse()), ...put('MIXING_PASS', rest.filter(mixes)), ...last]
  return [...put('OPAQUE_PASS', rest), ...last]
}
export const empty = () => ({
  color: new Float32Array(N * 3).fill(255),
  alpha: new Uint8Array(N).fill(255),
  near: new Int8Array(N).fill(-1),
  by: Array(N).fill(''),
})
// One draw call. `rank` is the place of the plot from the back to the front, and `near` is the rank of the nearest plot so far.
// In 2D, plots have one depth, so the later one lies on top. Only the spheres of meshscatter! rise above the others.
export function drawn(frame, plot, rank, name, pass, d) {
  if (d == 2 && name == 'meshscatter') rank = 99
  else if (d == 2 && pass != 'HIDING_PASS' && pass != 'MIXING_PASS') rank = 50
  const color = frame.color.slice(),
    alpha = frame.alpha.slice(),
    near = frame.near.slice(),
    by = frame.by.slice()
  for (let i = 0; i < N; i++) {
    if (!plot.drew[i] || rank < near[i]) continue
    const through = 1 - plot.opacity[i] / 255
    for (let c = 0; c < 3; c++) color[3 * i + c] = Math.round(plot.color[3 * i + c] + color[3 * i + c] * through)
    if (!(KEEPS.includes(name) && plot.alpha[i] == 255)) alpha[i] = plot.alpha[i]
    if (pass == 'OPAQUE_PASS' || pass == 'HIDING_PASS') ((near[i] = rank), (by[i] = name))
  }
  return { color, alpha, near, by }
}
// The edges that a line or a marker saves in the alpha.
export const edges = code => {
  if (code == 0 || code > 242) return { exist: 0, flat: false, before: 2, after: 2 }
  const flat = code <= 121,
    r = flat ? code : code - 121
  let before = 2,
    after = 2
  if (r <= 81) {
    before = (Math.floor((r - 1) / 9) + 0.5) / 9
    after = (((r - 1) % 9) + 0.5) / 9
  } else if (r <= 100) before = (r - 82 + 0.5) / 17
  else if (r <= 119) after = (r - 101 + 0.5) / 17
  return { exist: 1, flat, before, after }
}
// smooth.wgsl, line by line.
export function smooth(frame) {
  const out = new Float32Array(N * 3),
    clamp = (x, a, b) => Math.min(Math.max(x, a), b)
  const at = (x, y) => {
    const i = clamp(y, 0, H - 1) * W + clamp(x, 0, W - 1)
    return [frame.color[3 * i] / 255, frame.color[3 * i + 1] / 255, frame.color[3 * i + 2] / 255, frame.alpha[i]]
  }
  const byEdges = (own, near) => {
    const mine = edges(own[3]),
      parts = [0, 0, 0, 0],
      beside = []
    for (let k = 0; k < 4; k++) {
      const flat = k < 2,
        before = k % 2 == 0,
        o = edges(near[k][3])
      beside[k] = o.exist && o.flat != flat ? [o.before, o.after] : [2, 2]
      const fromMe = mine.flat == flat ? (before ? mine.before : mine.after) : 2,
        fromIt = o.flat == flat ? (before ? o.after : o.before) : 2
      if (fromMe < 2) parts[k] = Math.max(0.5 - fromMe, 0)
      else if (fromIt < 2) parts[k] = clamp(fromIt - 0.5, 0, 0.5)
    }
    if (!mine.exist) {
      const keep = parts[0] + parts[1] >= parts[2] + parts[3] ? [1, 1, 0, 0] : [0, 0, 1, 1]
      for (let k = 0; k < 4; k++) parts[k] *= keep[k]
      if (parts.every(p => p == 0))
        for (let k = 0; k < 2; k++)
          for (let j = 0; j < 2; j++) {
            const a = beside[k][1 - j],
              b = beside[2 + j][1 - k]
            if (a >= 2 || b >= 2) continue
            const l = Math.hypot(1 + b, 1 + a),
              share = clamp(0.5 + (a * (1 + b) - (1 + a)) / l, 0, 0.5)
            parts[k] = 0.5 * share
            parts[2 + j] = 0.5 * share
          }
    }
    const weight = parts.reduce((a, b) => a + b),
      scale = 1 / Math.max(weight, 1)
    return [0, 1, 2].map(c => own[c] * (1 - weight * scale) + scale * parts.reduce((s, p, k) => s + p * near[k][c], 0))
  }
  const one = (x, y) => {
    const own = at(x, y)
    if (own[3] == 0) return own
    const n = at(x, y - 1),
      s = at(x, y + 1),
      w = at(x - 1, y),
      e = at(x + 1, y),
      five = [own, n, s, w, e]
    if (five.some(p => edges(p[3]).exist)) return byEdges(own, [n, s, w, e])
    if (five.some(p => p[3] < 255)) return own
    const far = [0, 1, 2].map(c => Math.max(...five.map(p => p[c])) - Math.min(...five.map(p => p[c]))),
      f = Math.max(...far),
      c = far[1] == f ? 1 : far[0] == f ? 0 : 2,
      L = (X, Y) => at(X, Y)[c]
    const m = own[c],
      ln = n[c],
      ls = s[c],
      lw = w[c],
      le = e[c],
      most = Math.max(m, ln, ls, lw, le),
      range = most - Math.min(m, ln, ls, lw, le)
    if (range < Math.max(0.03, 0.1 * most)) return own
    const nw = L(x - 1, y - 1),
      ne = L(x + 1, y - 1),
      sw = L(x - 1, y + 1),
      se = L(x + 1, y + 1),
      A = Math.abs
    const flat = A(nw + sw - 2 * lw) + 2 * A(ln + ls - 2 * m) + A(ne + se - 2 * le) >= A(nw + ne - 2 * ln) + 2 * A(lw + le - 2 * m) + A(sw + se - 2 * ls)
    const before = flat ? ln : lw,
      after = flat ? ls : le,
      side = A(before - m) >= A(after - m) ? -1 : 1,
      ax = flat ? 0 : side,
      ay = flat ? side : 0,
      lx = flat ? 1 : 0,
      ly = flat ? 0 : 1,
      other = side < 0 ? before : after,
      middle = 0.5 * (m + other),
      enough = 0.25 * A(other - m)
    const ends = [16, 16],
      differs = [0, 0]
    for (let k = 0; k < 2; k++)
      for (let i = 1, way = k ? 1 : -1; i <= 16; i++) {
        const X = x + way * i * lx,
          Y = y + way * i * ly
        differs[k] = 0.5 * (L(X, Y) + L(X + ax, Y + ay)) - middle
        if (A(differs[k]) >= enough) {
          ends[k] = i
          break
        }
      }
    const first = ends[0] < ends[1],
      nearest = (first ? ends[0] : ends[1]) - 0.5,
      length = ends[0] + ends[1] - 1,
      difference = first ? differs[0] : differs[1]
    let share = 0
    const t = first ? -ends[0] : ends[1],
      row = L(x + t * lx - ax, y + t * ly - ay)
    if (A(row - m) < A(row - other) && m < middle != difference < 0 && A(difference) >= enough) share = Math.max(0.5 - nearest / length, 0)
    let mixed = side < 0 ? (flat ? n : w) : flat ? s : e
    const up = A(ln - m) >= A(ls - m) ? -1 : 1,
      left = A(lw - m) >= A(le - m) ? -1 : 1,
      by = up < 0 ? n : s,
      bx = left < 0 ? w : e,
      fr = 0.5 * (by[c] + bx[c]),
      nr = 0.5 * A(fr - m),
      nearer = (X, Y) => {
        const h = L(X, Y)
        return A(h - m) < A(h - fr)
      }
    if (A(by[c] - fr) < 0.5 * nr && A((up < 0 ? ls : ln) - m) < nr && A((left < 0 ? le : lw) - m) < nr) {
      const steps = [0, 0],
        turns = [0, 0]
      for (let k = 0; k < 2; k++)
        for (let i = 1, way = k ? 1 : -1; i <= 16; i++) {
          const X = x + way * i * left,
            Y = y - way * i * up
          if (!nearer(X, Y)) {
            turns[k] = -1
            break
          }
          if (nearer(X, Y + up) || nearer(X + left, Y)) {
            turns[k] = 1
            break
          }
          steps[k] = i
        }
      const count = steps[0] + steps[1] + 1
      if (count > 1 && count >= length) {
        const along = turns[0] == turns[1] ? 0.5 : ((turns[0] < turns[1] ? steps[0] : steps[1]) + 0.5) / count
        share = 0.5 * (1 - along) ** 2
        mixed = [0, 1, 2].map(q => 0.5 * (by[q] + bx[q]))
      }
    }
    const q = clamp((A((2 * (ln + ls + lw + le) + nw + ne + sw + se) / 12 - m) / range - 0.6) / 0.4, 0, 1)
    share = Math.max(share, 0.5 * q * q * (3 - 2 * q))
    return [0, 1, 2].map(k => own[k] + (mixed[k] - own[k]) * share)
  }
  for (let y = 0; y < H; y++)
    for (let x = 0; x < W; x++) {
      const p = one(x, y)
      for (let c = 0; c < 3; c++) out[3 * (y * W + x) + c] = p[c] * 255
    }
  return out
}
// Read a file of `save_parts` in `figures.jl`: a line of JSON, and the bytes of the parts.
export function unpack(bytes, size) {
  const end = bytes.indexOf(10),
    about = JSON.parse(new TextDecoder().decode(bytes.subarray(0, end)))
  return { ...about, part: name => bytes.subarray(end + 1 + about.parts[name] * size, end + 1 + (about.parts[name] + 1) * size) }
}
export const layerOf = part => ({
  color: part.subarray(0, 3 * N),
  opacity: part.subarray(3 * N, 4 * N),
  alpha: part.subarray(4 * N, 5 * N),
  drew: part.subarray(5 * N),
})
