// Draws a figure with WgpuMakie's web viewer, in a page without Julia. Julia recorded the messages that
// draw the figure (see record.jl), and the page takes the part of Julia from there: it changes the
// recorded scenes and plots, and sends them to the viewer again.
//
//     Julia, once:     figure ── messages ──▶ figs/attractor.bin
//     in the page:     figs/attractor.bin ──▶ viewer ──▶ canvas
//                      a slider moves ──▶ changed plots ──▶ viewer
import init, { WebViewer } from './viewer/wgpu_makie_web.js'

// The files are compressed with gzip, so that every server sends them small.
const unzip = async url => {
  const answer = await fetch(url)
  if (!answer.ok) throw new Error(`${url}: ${answer.status}`)
  return new Response(answer.body.pipeThrough(new DecompressionStream('gzip')), {
    headers: { 'content-type': 'application/wasm' }
  })
}
export const load = async url => new Uint8Array(await (await unzip(url)).arrayBuffer())

let viewer // the WebAssembly module, loaded once for all figures
let creating = Promise.resolve() // the viewers of a page share one graphics device, so one starts after the other

export async function openFigure(canvas, url) {
  if (!(await navigator.gpu?.requestAdapter())) throw new Error('no WebGPU')
  const [recorded] = await Promise.all([load(url), (viewer ??= init({ module_or_path: unzip('./viewer/viewer.wasm.gz') }))])
  const drawing = await (creating = creating.catch(() => {}).then(() => WebViewer.create(canvas)))
  const scenes = new Map(),
    plots = new Map()
  const view = new DataView(recorded.buffer)
  for (let at = 0; at < recorded.length;) {
    const size = view.getUint32(at, true),
      message = recorded.subarray(at + 4, at + 4 + size)
    drawing.apply_message_bytes(recorded.subarray(at, (at += 4 + size)))
    const { op, messages } = decode(message)
    for (const m of op === 'batch' ? messages : []) {
      if (m.op === 'upsert_scene') scenes.set(m.scene.id.toString(16), m.scene)
      if (m.op === 'upsert_plot') plots.set(m.plot.id.toString(16), m.plot)
    }
  }
  // Compile the programs of the graphics card that the plots need. In Safari, a frame that needs one of them would stop the page.
  for (let compiled; (compiled = drawing.compile()); ) await compiled
  let bar = 0,
    width = 1,
    height = 1
  return {
    scenes,
    plots,
    /** Send what changed: scenes and plots as they are now, and the new points of a plot. */
    send(changes) {
      const messages = changes.map(c =>
        c.points
          ? {
              op: 'update_plot_buffer',
              id: c.plot.id,
              field: 'positions',
              offset_elems: 0,
              total_elems: c.points.length,
              data: floats(c.points)
            }
          : 'primitive' in c
            ? { op: 'upsert_plot', plot: c }
            : { op: 'upsert_scene', scene: c }
      )
      if (messages.length) drawing.apply_message_bytes(encode({ op: 'batch', messages }))
    },
    /** Give the figure the size of its box. The viewer's toolbar needs Julia, so it stays above the box, out of sight. */
    resize(w, h) {
      width = w
      height = h
      const fit = () => {
        const ratio = Math.min(devicePixelRatio, 2)
        canvas.style.cssText = `position:absolute;left:0;top:${-bar}px;width:${w}px;height:${h + bar}px;display:block`
        canvas.width = Math.round(w * ratio)
        canvas.height = Math.round((h + bar) * ratio)
        drawing.resize(w, h + bar, ratio)
      }
      fit()
      if (!bar) {
        drawing.render_frame()
        bar = h - drawing.plot_size()[1]
        fit()
      }
    },
    draw: () => {
      drawing.render_frame()
      drawing.drain_outbound_bytes()
    },
    get size() {
      return [width, height]
    }
  }
}

export const floats = values => ({
  dtype: 'f32',
  len: values.length,
  bytes: new Uint8Array(values.buffer, values.byteOffset, values.byteLength)
})
export const read = buffer => new Float32Array(buffer.bytes.slice().buffer)

/** Line segments that are being drawn: at `u` = 0 none, at 1 all of them. Each one grows from its middle, or from its first
    point if `from` is 0, and starts a little after the one before it. */
export function growing(segments, u, from = 0.5) {
  if (u >= 1) return segments
  const n = segments.length / 6,
    out = new Float32Array(segments.length)
  for (let k = 0; k < n; k++) {
    const v = Math.min(1, Math.max(0, (u - (0.6 * k) / n) / 0.4)),
      grown = 1 - (1 - v) ** 3
    for (let q = 0; q < 3; q++) {
      const a = segments[6 * k + q],
        b = segments[6 * k + 3 + q],
        m = a + (b - a) * from
      out[6 * k + q] = m + (a - m) * grown
      out[6 * k + 3 + q] = m + (b - m) * grown
    }
  }
  return out
}

// Cameras, as Makie computes them: 4 × 4 matrices, column by column.
/** Show the rectangle `limits` = [left, right, bottom, top] of the data in `scene`. */
export function flat(scene, [l, r, b, t], [x, y, w, h]) {
  const m = [2 / (r - l), 0, 0, 0, 0, 2 / (t - b), 0, 0, 0, 0, -1e-4, 0, -(r + l) / (r - l), -(t + b) / (t - b), 0, 1]
  scene.viewport = [x, y, w, h]
  Object.assign(scene.camera, {
    view: [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1],
    projection: m,
    projectionview: m,
    resolution: [w, h]
  })
  return scene
}
/** Look at `to` from `from`, with an angle of view of `angle` degrees. */
export function look(scene, from, to, angle, [x, y, w, h]) {
  const sub = (a, b) => a.map((v, k) => v - b[k]),
    dot = (a, b) => a.reduce((s, v, k) => s + v * b[k], 0)
  const cross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]],
    unit = a => a.map(v => v / Math.hypot(...a))
  const f = unit(sub(to, from)),
    s = unit(cross(f, [0, 0, 1])),
    u = cross(s, f),
    near = 0.05,
    far = 60,
    k = 1 / Math.tan((angle * Math.PI) / 360)
  const view = [s[0], u[0], -f[0], 0, s[1], u[1], -f[1], 0, s[2], u[2], -f[2], 0, -dot(s, from), -dot(u, from), dot(f, from), 1]
  const projection = [
    (k * h) / w,
    0,
    0,
    0,
    0,
    k,
    0,
    0,
    0,
    0,
    (far + near) / (near - far),
    -1,
    0,
    0,
    (2 * far * near) / (near - far),
    0
  ]
  const projectionview = view.map((_, i) =>
    [0, 1, 2, 3].reduce((sum, j) => sum + projection[j * 4 + (i % 4)] * view[(i >> 2) * 4 + j], 0)
  )
  scene.viewport = [x, y, w, h]
  Object.assign(scene.camera, {
    view,
    projection,
    projectionview,
    eyeposition: from,
    lookat: to,
    upvector: [0, 0, 1],
    fov: angle,
    near,
    far,
    resolution: [w, h]
  })
  return scene
}

/** A colour of the stylesheet, such as `--accent`, as the viewer takes it. */
const probe = document.createElement('i'),
  pixel = Object.assign(document.createElement('canvas'), { width: 1, height: 1 }).getContext('2d', { willReadFrequently: true })
export function color(name, alpha = 1) {
  if (!probe.isConnected) {
    probe.hidden = true
    document.body.append(probe)
  }
  probe.style.color = `var(${name})`
  pixel.fillStyle = getComputedStyle(probe).color
  pixel.fillRect(0, 0, 1, 1)
  const [r, g, b] = pixel.getImageData(0, 0, 1, 1).data
  return [r / 255, g / 255, b / 255, alpha]
}

// MessagePack, as much of it as the viewer's messages use. The ids of plots and scenes are BigInt.
function decode(bytes) {
  const dv = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength),
    text = new TextDecoder()
  let at = 0
  const take = n => bytes.subarray(at, (at += n)),
    number = (kind, size) => dv['get' + kind]((at += size) - size)
  const map = n => {
    const o = {}
    while (n--) {
      const k = value()
      o[k] = value()
    }
    return o
  }
  const list = n => Array.from({ length: n }, value)
  function value() {
    const b = number('Uint8', 1)
    if (b < 0x80) return b
    if (b < 0x90) return map(b & 15)
    if (b < 0xa0) return list(b & 15)
    if (b < 0xc0) return text.decode(take(b & 31))
    if (b >= 0xe0) return b - 256
    switch (b) {
      case 0xc0:
        return null
      case 0xc2:
        return false
      case 0xc3:
        return true
      case 0xc4:
        return take(number('Uint8', 1))
      case 0xc5:
        return take(number('Uint16', 2))
      case 0xc6:
        return take(number('Uint32', 4))
      case 0xca:
        return number('Float32', 4)
      case 0xcb:
        return number('Float64', 8)
      case 0xcc:
        return number('Uint8', 1)
      case 0xcd:
        return number('Uint16', 2)
      case 0xce:
        return number('Uint32', 4)
      case 0xcf:
        return number('BigUint64', 8)
      case 0xd0:
        return number('Int8', 1)
      case 0xd1:
        return number('Int16', 2)
      case 0xd2:
        return number('Int32', 4)
      case 0xd3:
        return Number(number('BigInt64', 8))
      case 0xd9:
        return text.decode(take(number('Uint8', 1)))
      case 0xda:
        return text.decode(take(number('Uint16', 2)))
      case 0xdb:
        return text.decode(take(number('Uint32', 4)))
      case 0xdc:
        return list(number('Uint16', 2))
      case 0xdd:
        return list(number('Uint32', 4))
      case 0xde:
        return map(number('Uint16', 2))
      case 0xdf:
        return map(number('Uint32', 4))
    }
    throw new Error(`MessagePack byte ${b}`)
  }
  return value()
}

// The message with its length in front, as the viewer takes it.
function encode(root) {
  const chunks = [],
    text = new TextEncoder(),
    scratch = new DataView(new ArrayBuffer(8))
  let head = [0, 0, 0, 0]
  const put = (kind, size, v) => {
    scratch['set' + kind](0, v)
    for (let k = 0; k < size; k++) head.push(scratch.getUint8(k))
  }
  const str = s => {
    const b = text.encode(s)
    b.length < 32 ? head.push(0xa0 | b.length) : (head.push(0xdb), put('Uint32', 4, b.length))
    head.push(...b)
  }
  const value = v => {
    if (v === null || v === undefined) head.push(0xc0)
    else if (typeof v === 'boolean') head.push(v ? 0xc3 : 0xc2)
    else if (typeof v === 'bigint') {
      head.push(0xcf)
      put('BigUint64', 8, v)
    } else if (typeof v === 'number') {
      if (Number.isInteger(v) && v >= 0 && v < 2 ** 32) {
        head.push(0xce)
        put('Uint32', 4, v)
      } else if (Number.isInteger(v) && v < 0 && v >= -(2 ** 31)) {
        head.push(0xd2)
        put('Int32', 4, v)
      } else {
        head.push(0xcb)
        put('Float64', 8, v)
      }
    } else if (typeof v === 'string') str(v)
    else if (v instanceof Uint8Array) {
      head.push(0xc6)
      put('Uint32', 4, v.length)
      chunks.push(Uint8Array.from(head), v)
      head = []
    } else if (Array.isArray(v)) {
      head.push(0xdd)
      put('Uint32', 4, v.length)
      v.forEach(value)
    } else {
      const keys = Object.keys(v)
      head.push(0xdf)
      put('Uint32', 4, keys.length)
      for (const k of keys) {
        str(k)
        value(v[k])
      }
    }
  }
  value(root)
  chunks.push(Uint8Array.from(head))
  const out = new Uint8Array(chunks.reduce((n, c) => n + c.length, 0))
  chunks.reduce((at, c) => (out.set(c, at), at + c.length), 0)
  new DataView(out.buffer).setUint32(0, out.length - 4, true)
  return out
}
