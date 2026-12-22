// What the viewer in Julia needs of the page: the bytes of the messages, the objects of WebGPU, and the shaders.
const COMMON = `
struct Uniforms { clip: mat4x4f, place: mat4x4f, strokecolor: vec4f, view: vec4f, scale: vec3f, alpha: f32, px: f32, strokewidth: f32, cap: u32, segments: u32, time: f32, effect: f32 }
@group(0) @binding(0) var<uniform> u: Uniforms;
@group(0) @binding(1) var<storage, read> positions: array<vec4f>;
@group(0) @binding(2) var<storage, read> colors: array<vec4f>;
fn color_of(i: u32) -> vec4f { return colors[min(i, arrayLength(&colors) - 1u)]; }
fn painted(c: vec4f, alpha: f32) -> vec4f { let a = max(c.a * alpha * u.alpha, -SALT); return vec4f(c.rgb * a, a); }
`
// Triangles in one colour, or with a colour at each corner.
const FLAT = COMMON + `
struct Out { @builtin(position) at: vec4f, @location(0) color: vec4f }
@vertex fn vs(@builtin(vertex_index) i: u32) -> Out { let p = u.clip * vec4f(positions[i].xyz, 1); return Out(vec4f(p.xy, 0.5 * p.w, p.w), color_of(i)); }
@fragment fn fs(in: Out) -> @location(0) vec4f { return painted(in.color, 1); }
`
const LINES = COMMON + `
@group(0) @binding(3) var<storage, read> widths: array<f32>;
struct Out { @builtin(position) at: vec4f, @location(0) color: vec4f, @location(1) @interpolate(flat) half_width: f32,
  // On the screen: the point before the segment, its two points, and the point after it.
  @location(2) @interpolate(flat) start: vec4f, @location(3) @interpolate(flat) end: vec4f, @location(4) @interpolate(flat) joined: vec2u }
fn screen(i: u32) -> vec2f { let p = u.clip * vec4f(positions[i].xyz, 1); return u.view.xy + (p.xy / p.w * vec2f(0.5, -0.5) + 0.5) * u.view.zw; }
// Whether a point is there, or a gap (NaN). The bits tell it, because Metal may compile comparisons as if NaN didn't exist.
fn valid(p: vec4f) -> bool { return all((bitcast<vec3u>(p.xyz) & vec3u(0x7fffffff)) < vec3u(0x7f000000)); }
@vertex fn vs(@builtin(vertex_index) corner: u32, @builtin(instance_index) piece: u32) -> Out {
  var out: Out;
  let i = piece * (1 + u.segments); let last = arrayLength(&positions) - 1;
  if (!(valid(positions[i]) && valid(positions[i + 1]))) { out.at = vec4f(2, 2, 2, 1); return out; }  // outside the picture
  let before = u.segments == 0 && i > 0 && valid(positions[max(i, 1) - 1]);
  let after = u.segments == 0 && i + 1 < last && valid(positions[min(i + 2, last)]);
  let a = screen(i); let b = screen(i + 1);
  out.joined = vec2u(u32(before), u32(after));
  out.start = vec4f(screen(select(i, i - 1, before)), a); out.end = vec4f(b, screen(select(i + 1, i + 2, after)));
  let end = corner >> 1; let at = i + end;
  out.color = color_of(at);
  // A line thinner than 0.8 pixels is drawn that wide, but paler, so a line of width 0 disappears.
  let width = widths[min(at, arrayLength(&widths) - 1)] * u.px;
  out.half_width = 0.5 * max(0.8, width); out.color.a *= min(1, width / 0.8);
  let long = distance(a, b); let dir = select(vec2f(1, 0), (b - a) / long, long > 1e-4);
  let e = f32(end); let side = f32(corner & 1) * 2 - 1;
  let p = mix(a, b, e) + (out.half_width + 1) * (dir * (e * 2 - 1) + vec2f(-dir.y, dir.x) * side);
  out.at = vec4f(((p - u.view.xy) / u.view.zw - 0.5) * vec2f(2, -2), 0.5, 1);
  return out;
}
fn to_segment(p: vec2f, a: vec2f, b: vec2f) -> f32 { let d = b - a; return distance(p, a + d * clamp(dot(p - a, d) / max(dot(d, d), 1e-8), 0, 1)); }
@fragment fn fs(in: Out) -> @location(0) vec4f {
  let p = in.at.xy; let a = in.start.zw; let b = in.end.xy;
  let near = to_segment(p, a, b);
  // Where two joined segments overlap, only the nearer one draws, or their soft edges would add up.
  if ((in.joined.x != 0 && to_segment(p, in.start.xy, a) <= near) || (in.joined.y != 0 && to_segment(p, b, in.end.zw) < near)) { discard; }
  var away = near;
  let long = distance(a, b); let dir = select(vec2f(1, 0), (b - a) / long, long > 1e-4);
  let x = dot(p - a, dir); let y = abs(dot(p - a, vec2f(-dir.y, dir.x)));
  let beyond = max(-x, x - long); let round = select(in.joined.x, in.joined.y, x > 0.5 * long) != 0 || u.cap == 2;
  if (!round && beyond > -in.half_width) { away = max(y, beyond + select(in.half_width, 0, u.cap == 1)); }
  return painted(in.color, 1 - smoothstep(-0.7071, 0.7071, away - in.half_width));
}
`
// The square of a marker or a letter, with room for soft edges and a stroke.
const BOX = COMMON + `
struct Box { size: vec2f, corner: vec2f, offset: vec3f, _pad: f32, rotation: vec4f }
@group(0) @binding(3) var<storage, read> boxes: array<Box>;
struct Out { @builtin(position) at: vec4f, @location(0) uv: vec2f, @location(1) @interpolate(flat) color: vec4f, @location(2) @interpolate(flat) piece: u32, @location(3) @interpolate(flat) pixels: vec2f }
fn turn(q: vec4f, v: vec3f) -> vec3f { return v + 2 * cross(q.xyz, cross(q.xyz, v) + q.w * v); }
@vertex fn vs(@builtin(vertex_index) corner: u32, @builtin(instance_index) i: u32) -> Out {
  var out: Out;
  let box = boxes[min(i, arrayLength(&boxes) - 1)];
  let p = u.place * vec4f(positions[i].xyz, 1); let size = u.scale.xy * box.size;
  let centre = u.clip * vec4f(p.xyz / p.w + u.scale * box.offset, 1);
  let right = u.clip * vec4f(turn(box.rotation, vec3f(1, 0, 0)), 0); let up = u.clip * vec4f(turn(box.rotation, vec3f(0, 1, 0)), 0);
  // The size of the square in pixels.
  out.pixels = abs(size) * vec2f(length(right.xy * u.view.zw), length(up.xy * u.view.zw)) * 0.5 / centre.w;
  let room = (1 + max(u.strokewidth, 0) * u.px) / max(out.pixels, vec2f(1e-3));
  out.uv = select(-room, 1 + room, vec2<bool>((corner >> 1) != 0, (corner & 1) != 0));
  let at = u.scale.xy * box.corner + size * vec2f(out.uv.x, 1 - out.uv.y);
  let c = centre + right * at.x + up * at.y;
  out.at = vec4f(c.xy, 0.5 * c.w, c.w); out.color = color_of(i); out.piece = i;
  return out;
}
`
const SHAPES = {
  0: 'return 0.5 * min(size.x, size.y) - length(p);',
  1: 'let d = abs(p) - 0.5 * size; return -(length(max(d, vec2f(0))) + min(0, max(d.x, d.y)));',
  2: 'let d = abs(p) - 0.3 * size; return 0.2 * min(size.x, size.y) - length(max(d, vec2f(0))) - min(0, max(d.x, d.y));',
  4: 'let q = p / size; return -max(max(abs(q.x - q.y), abs(q.x + q.y)) * 1.4142 - 0.3536, q.y) * min(size.x, size.y);',
}
// How far a point lies inside a marker, in pixels, gives its colour or that of its stroke.
const MARKERS = shape => BOX + `
fn inside(p: vec2f, size: vec2f) -> f32 { ${SHAPES[shape]} }
fn soft(d: f32) -> f32 { return smoothstep(-0.7071, 0.7071, d); }
@fragment fn fs(in: Out) -> @location(0) vec4f {
  let d = inside((in.uv - 0.5) * in.pixels, in.pixels); let w = u.strokewidth * u.px;
  let outer = soft(d + max(w, 0)); let inner = select(outer, soft(d + min(w, 0)), w != 0);
  return painted(in.color, inner) + painted(u.strokecolor, outer - inner);
}
`
const COVERED = `
// Where a piece that goes one way reaches the height y.
fn x_at(a: vec2f, c: vec2f, b: vec2f, y: f32) -> f32 {
  let k = a.y - 2 * c.y + b.y; let h = c.y - a.y; let r = sqrt(max(h * h - k * (a.y - y), 0));
  let q = h + select(-r, r, b.y > a.y);
  let t = select(clamp((y - a.y) / q, 0, 1), 0, q == 0);
  return mix(mix(a.x, c.x, t), mix(c.x, b.x, t), t);
}
// The integral of clamp(x, 0, 1).
fn area(x: f32) -> f32 { let c = clamp(x, 0, 1); return 0.5 * c * c + max(x - 1, 0); }
// The share of the rectangle with the corner low and the sides size that the pieces from first to last enclose.
fn covered_box(first: u32, last: u32, low: vec2f, size: vec2f) -> f32 {
  var sum = 0.0;
  for (var i = first; i < last; i++) {
    let p = pieces[i]; let a = (p.a - low) / size; let c = (p.c - low) / size; let b = (p.b - low) / size;
    let y0 = clamp(a.y, 0, 1); let y1 = clamp(b.y, 0, 1);
    if (y0 == y1 || min(min(a.x, b.x), c.x) >= 1) { continue; }
    let left = 1 - x_at(a, c, b, y0); let right = 1 - x_at(a, c, b, y1); let d = right - left;
    sum += (y1 - y0) * select((area(right) - area(left)) / d, clamp(0.5 * (left + right), 0, 1), abs(d) < 1e-3);
  }
  return min(abs(sum), 1);
}
`
// The share of a pixel that a letter covers. For each piece of the outline, the shader computes the part of the
// pixel to the right of the piece, counted positive if the piece goes down and negative if it goes up. The sum is
// the part inside the letter.
const LETTERS = BOX + `
struct Piece { a: vec2f, c: vec2f, b: vec2f }
@group(0) @binding(4) var<storage, read> letters: array<vec2u>;
@group(0) @binding(5) var<storage, read> pieces: array<Piece>;
` + COVERED + `
fn covered(in: Out) -> f32 {
  let pixel = max(fwidth(in.uv), vec2f(1e-6)); let letter = letters[in.piece]; return covered_box(letter.x, letter.x + letter.y, in.uv - 0.5 * pixel, pixel);
}
`
const PLAIN = LETTERS + `
@fragment fn fs(in: Out) -> @location(0) vec4f { return painted(in.color, covered(in)); }
`
// With a stroke outside the outline: a pixel is in the stroke if the outline is near.
const OUTLINED = LETTERS + `
fn to_segment(p: vec2f, a: vec2f, b: vec2f) -> f32 { let d = b - a; return distance(p, a + d * clamp(dot(p - a, d) / max(dot(d, d), 1e-8), 0, 1)); }
@fragment fn fs(in: Out) -> @location(0) vec4f {
  let fill = covered(in); let letter = letters[in.piece]; let p = in.uv * in.pixels; var away = 1e9;
  for (var i = letter.x; i < letter.x + letter.y; i++) {
    let a = pieces[i].a * in.pixels; let b = pieces[i].b * in.pixels; let middle = 0.25 * (a + b) + 0.5 * pieces[i].c * in.pixels;
    away = min(away, min(to_segment(p, a, middle), to_segment(p, middle, b)));
  }
  let outer = max(fill, 1 - smoothstep(-0.7071, 0.7071, away - u.strokewidth * u.px));
  return painted(in.color, fill) + painted(u.strokecolor, outer - fill);
}
`
// A text that changes. `Area` is one rectangle of it, in the units of the text and around its anchor.
const CHANGE = COMMON + `
struct Area { box: vec4f, a: vec4f, b: vec4f, rotation: vec4f, color_a: vec4f, color_b: vec4f, height: f32, _unused: f32, ink_a: vec2f, ink_b: vec2f, _pad: vec2f, inks: vec4f }
struct Piece { a: vec2f, c: vec2f, b: vec2f, share: vec2f }
@group(0) @binding(3) var<storage, read> areas: array<Area>;
@group(0) @binding(5) var<storage, read> pieces: array<Piece>;
` + COVERED + `
struct Out { @builtin(position) at: vec4f, @location(0) p: vec2f, @location(1) @interpolate(flat) i: u32 }
fn turn(q: vec4f, v: vec3f) -> vec3f { return v + 2 * cross(q.xyz, cross(q.xyz, v) + q.w * v); }
@vertex fn vs(@builtin(vertex_index) corner: u32, @builtin(instance_index) i: u32) -> Out {
  var out: Out; let area = areas[i]; let p = u.place * vec4f(positions[i].xyz, 1);
  out.p = select(area.box.xy, area.box.zw, vec2<bool>((corner >> 1) != 0, (corner & 1) != 0)); out.i = i;
  let c = u.clip * vec4f(p.xyz / p.w + turn(area.rotation, vec3f(out.p, 0)), 1);
  out.at = vec4f(c.xy, 0.5 * c.w, c.w); return out;
}
`
// The text melts, flows and hardens. The shader computes which share of a rectangle around each point is ink. For a
// rectangle of one pixel, that is the letter with its soft edge. For a larger one, the share changes slowly
// from place to place, and the line where it passes level is the edge of a liquid: corners become round, and
// letters that are near run together. Halfway, when no letter can be recognized, the ink of the old text
// gives way to that of the new one.
const MELTED = CHANGE + `
@fragment fn fs(in: Out) -> @location(0) vec4f {
  let area = areas[in.i]; let pixel = max(fwidth(in.p), vec2f(1e-6));
  // The left end of the text melts first.
  let left = min(area.a.x, area.b.x); let right = max(area.a.z, area.b.z); let late = clamp((in.p.x - left) / (right - left), 0, 1);
  let t = clamp(u.time * 1.3 - 0.3 * late, 0, 1);
  let heat = smoothstep(0, 0.42, t) * (1 - smoothstep(0.58, 1, t)); let mixed = smoothstep(0.36, 0.64, t);
  // How much ink makes a liquid: half of what lies around the middle of a stroke, or around the middle of the text.
  let round = area.height * heat * 0.14; let wide = pixel + round;
  let level = mix(0.5, 0.6, heat) * max(clamp(0.8 * area.inks.xz / (1.5 * round + 1e-6), vec2f(0), vec2f(1)), area.inks.yw);
  let ink = ink_at(area, in.p, round, wide, mixed, level);
  // From one pixel to the next, the ink can't change by more than this.
  let most = max(pixel.x / wide.x, pixel.y / wide.y) / min(level.x, level.y);
  var edge = f32(ink > 1);
  if (round <= 0) { edge = clamp(0.5 * ink, 0, 1); }
  else if (abs(ink - 1) < most) {
    // Near the edge of the liquid, how fast the ink changes gives an edge that is one pixel wide. (The differences
    // between neighbouring pixels, dpdx and dpdy, are wrong where two rectangles meet.)
    let change = vec2f(ink_at(area, in.p + vec2f(pixel.x, 0), round, wide, mixed, level), ink_at(area, in.p + vec2f(0, pixel.y), round, wide, mixed, level)) - ink;
    let liquid = clamp((ink - 1) / max(length(change), 0.1 * most) + 0.5, 0, 1);
    edge = mix(clamp(0.5 * ink, 0, 1), liquid, smoothstep(0, 0.1, heat));
  }
  return painted(mix(area.color_a, area.color_b, mixed), edge * color_of(in.i).a);
}
// The ink around the point p, where 1 is just enough for a liquid.
fn ink_at(area: Area, p: vec2f, round: f32, wide: vec2f, mixed: f32, level: vec2f) -> f32 {
  // The liquid flows from the width of one text to that of the other.
  let ends = mix(area.a.xz, area.b.xz, mixed); let size = ends.y - ends.x;
  let size_a = max(area.a.z - area.a.x, 1e-3); let size_b = max(area.b.z - area.b.x, 1e-3);
  // Nine overlapping rectangles, those in the middle counting more, make smooth drops.
  var ink = 0.0; let taps = select(9, 1, round <= 0);
  for (var k = 0; k < taps; k++) {
    let o = select(vec2f(f32(k % 3), f32(k / 3)) - 1, vec2f(0), taps == 1); let weight = select((2 - abs(o.x)) * (2 - abs(o.y)) / 16, 1, taps == 1);
    let q = p + 0.5 * round * o; let along = (q.x - ends.x) / size;
    if (mixed < 1) { let s = wide * vec2f(size_a / size, 1); ink += weight * (1 - mixed) / level.x * covered_box(u32(area.ink_a.x), u32(area.ink_a.y), vec2f(area.a.x + along * size_a, q.y) - 0.5 * s, s); }
    if (mixed > 0) { let s = wide * vec2f(size_b / size, 1); ink += weight * mixed / level.y * covered_box(u32(area.ink_b.x), u32(area.ink_b.y), vec2f(area.b.x + along * size_b, q.y) - 0.5 * s, s); }
  }
  return ink;
}
`
// The outline of each letter is drawn, and then filled. The old text goes the same way back.
const WRITTEN = CHANGE + `
fn to_segment(p: vec2f, a: vec2f, b: vec2f) -> f32 { let d = b - a; return distance(p, a + d * clamp(dot(p - a, d) / max(dot(d, d), 1e-8), 0, 1)); }
@fragment fn fs(in: Out) -> @location(0) vec4f {
  let area = areas[in.i]; let pixel = max(fwidth(in.p), vec2f(1e-6)); let old = area.ink_a.y > area.ink_a.x;
  let own = select(area.b, area.a, old); let late = clamp((0.5 * (area.box.x + area.box.z) - own.x) / (own.z - own.x), 0, 1);
  let t = select(clamp((u.time - 0.35 - 0.3 * late) / 0.35, 0, 1), 1 - clamp((u.time - 0.2 * late) / 0.3, 0, 1), old);
  let range = vec2u(select(area.ink_b, area.ink_a, old)); let drawn = smoothstep(0, 0.65, t); let filled = smoothstep(0.55, 1, t);
  if (t == 0) { discard; }
  let fill = filled * covered_box(range.x, range.y, in.p - 0.5 * pixel, pixel);
  var away = 1e9;
  if (filled < 1) { for (var i = range.x; i < range.y; i++) {
    let p = pieces[i]; let part = (drawn - p.share.x) / (p.share.y - p.share.x); if (part <= 0) { continue; }
    var begin = p.a; for (var k = 1; k <= 4; k++) {
      let s = min(part, f32(k) / 4); let to = mix(mix(p.a, p.c, s), mix(p.c, p.b, s), s); away = min(away, to_segment(in.p, begin, to)); begin = to; if (s == part) { break; }
    }
  } }
  // A line of one point, which gets thinner while the letter fills.
  let line = clamp(0.5 * (1 - filled) * max(1.2, area.height * 0.03) / pixel.x - away / pixel.x + 0.5, 0, 1) * min(1, 4 * (1 - filled));
  return painted(select(area.color_b, area.color_a, old), max(fill, line) * color_of(in.i).a);
}
`
const BLEND = `
struct Blend { all_a: vec4f, all_b: vec4f, stride_a: u32, stride_b: u32, width: u32, to: u32, first: u32, count: u32, t: f32 }
@group(0) @binding(0) var<uniform> u: Blend;
@group(0) @binding(1) var<storage, read> a: array<f32>;
@group(0) @binding(2) var<storage, read> b: array<f32>;
@group(0) @binding(3) var<storage, read_write> out: array<f32>;
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) id: vec3u) {
  let i = id.x;
  if (i >= u.count || u.t < -SALT) { return; }
  for (var k = 0u; k < u.width; k++) {
    var x = u.all_a[k]; var y = u.all_b[k];
    if (u.stride_a != 0) { x = a[i * u.stride_a + k]; }
    if (u.stride_b != 0) { y = b[i * u.stride_b + k]; }
    out[i * u.to + u.first + k] = mix(x, y, u.t);
  }
}`
// `mark` is called with a sentence after each step, and `changed` with the function that draws when a shader is ready, so that the page can show the parts that it draws.
export async function open(canvas, wasm, files, { points, mark = () => {}, changed = () => {}, fail = console.error, salt = 1, effect = 0 }) {
  const adapter = await navigator.gpu.requestAdapter()
  const device = await adapter.requestDevice({ requiredLimits: { maxStorageBufferBindingSize: adapter.limits.maxStorageBufferBindingSize, maxBufferSize: adapter.limits.maxBufferSize } })
  device.onuncapturederror = e => fail(e.error.message)
  mark('Connect to the graphics card')
  const format = navigator.gpu.getPreferredCanvasFormat(), context = canvas.getContext('webgpu'); context.configure({ device, format })
  const U = GPUBufferUsage, S = GPUShaderStage, NAMES = ['rectangles', 'lines', 'markers', 'letters', 'outlined markers', '', 'melting text', 'written text']
  const attach = () => device.createTexture({ size: [canvas.width, canvas.height], format, sampleCount: 4, usage: GPUTextureUsage.RENDER_ATTACHMENT }).createView()
  const color = attach()
  const layouts = [2, 3, 3, 5, 5, 5, 5, 5].map(n => device.createBindGroupLayout({ entries: Array.from({ length: n + 1 }, (_, binding) => ({ binding, visibility: S.VERTEX | S.FRAGMENT, buffer: { type: binding ? 'read-only-storage' : 'uniform' } })) }))
  const over = { srcFactor: 'one', dstFactor: 'one-minus-src-alpha' }, pipelines = new Map(), waiting = []; let queue = Promise.resolve()
  const module = code => device.createShaderModule({ code: code.replace('SALT', salt) })
  const pipeline = (kind, shape) => {
    const key = kind + ' ' + (kind === 2 ? shape : '')
    if (!pipelines.has(key)) {
      pipelines.set(key, null)
      if (kind === 2 && !SHAPES[shape]) return fail('marker shape ' + shape)
      // One after another, so that each one can draw as soon as it is ready: Safari reports shaders that it got together only when all are done.
      waiting.push(queue = queue.then(async () => {
        const m = module([FLAT, LINES, null, PLAIN, OUTLINED, null, MELTED, WRITTEN][kind] ?? MARKERS(shape))
        pipelines.set(key, await device.createRenderPipelineAsync({
          layout: device.createPipelineLayout({ bindGroupLayouts: [layouts[kind]] }), multisample: { count: 4 }, primitive: { topology: kind ? 'triangle-strip' : 'triangle-list' },
          vertex: { module: m, entryPoint: 'vs' }, fragment: { module: m, entryPoint: 'fs', targets: [{ format, blend: { color: over, alpha: over } }] },
        }))
        mark('Compile the shader for ' + NAMES[kind]); await changed(t => draw(t))
      }))
    }
    return pipelines.get(key)
  }
  const blenderMade = device.createComputePipelineAsync({ layout: 'auto', compute: { module: module(BLEND), entryPoint: 'main' } })
  const bytes = new Uint8Array(files.reduce((n, f) => n + f.length, 0)); let end = 0
  const ranges = files.map(f => { bytes.set(f, end); return [end, end += f.length] })
  const buffers = new Map(), groups = new Map(), inputs = new Map(), blends = new Map()
  const slot = (plot, k, size) => {
    const key = plot * 8 + k; let b = buffers.get(key)
    if (b?.size !== size) { b?.destroy(); b = device.createBuffer({ size, usage: U.COPY_DST | (k ? U.STORAGE : U.UNIFORM) }); buffers.set(key, b); groups.delete(plot) }
    return b
  }
  const input = (at, size, usage = U.STORAGE) => {
    const key = size ? at : -1; let b = inputs.get(key)
    if (!b) { b = device.createBuffer({ size: size || 16, usage: U.COPY_DST | usage }); if (size) device.queue.writeBuffer(b, 0, bytes, at, size); inputs.set(key, b) }
    return b
  }
  const group = (layout, list) => device.createBindGroup({ layout, entries: list.map((buffer, binding) => ({ binding, resource: { buffer } })) })
  let encoder, pass, blending, background, memory, blender
  const gpu = {
    byte: i => bytes[i],
    start: (r, g, b) => { encoder = device.createCommandEncoder(); background = { r: r / 255, g: g / 255, b: b / 255, a: 1 }; blending = encoder.beginComputePass(); blending.setPipeline(blender); pass = null },
    write: (plot, k, at, n) => device.queue.writeBuffer(slot(plot, k, n), 0, memory.buffer, at, n),
    blend: (plot, k, first, a, na, b, nb, size, count, at, n) => {
      const out = slot(plot, k, size), key = plot + ' ' + k + ' ' + first; let it = blends.get(key)
      if (it?.out !== out) { const u = device.createBuffer({ size: 64, usage: U.UNIFORM | U.COPY_DST }); blends.set(key, it = { u, out, group: group(blender.getBindGroupLayout(0), [u, input(a, na), input(b, nb), out]) }) }
      device.queue.writeBuffer(it.u, 0, memory.buffer, at, n); blending.setBindGroup(0, it.group); blending.dispatchWorkgroups(Math.ceil(count / 256))
    },
    draw: (plot, kind, shape, count, faces, x, y, w, h) => {
      const p = pipeline(kind, shape); if (!p) return
      x /= 64; y /= 64; w = Math.min(w / 64, canvas.width - x); h = Math.min(h / 64, canvas.height - y)  // Safari refuses a frame that reaches past the canvas, even by a rounding error
      pass ??= (blending.end(), blending = null, render())
      if (!groups.has(plot)) groups.set(plot, group(layouts[kind], [0, 1, 2, 3, 4].slice(0, [3, 4, 4, 5, 5, 5, 5, 5][kind]).map(k => buffers.get(plot * 8 + k)).concat(kind >= 3 ? buffers.get(plot * 8 + 5) ?? buffers.get(1) : [])))
      pass.setPipeline(p); pass.setBindGroup(0, groups.get(plot)); pass.setViewport(x, y, w, h, 0, 1)
      const l = Math.max(0, Math.round(x)), t = Math.max(0, Math.round(y)); pass.setScissorRect(l, t, Math.min(canvas.width, Math.round(x + w)) - l, Math.min(canvas.height, Math.round(y + h)) - t)
      if (kind) pass.draw(4, count); else { pass.setIndexBuffer(input(faces, 4 * count, U.INDEX), 'uint32'); pass.drawIndexed(count) }
    },
    finish: () => { blending?.end(); (pass ?? render()).end(); device.queue.submit([encoder.finish()]) },
  }
  const render = () => encoder.beginRenderPass({ colorAttachments: [{ view: color, resolveTarget: context.getCurrentTexture().createView(), clearValue: background, loadOp: 'clear', storeOp: 'discard' }] })
  const { instance } = await WebAssembly.instantiate(wasm, { gpu }), e = instance.exports; memory = e.memory
  mark('Compile the viewer (Julia)')
  ranges.forEach(([from, to], i) => e.receive(i + 1, from, to)); e.send_letters()
  mark('Read the two figures')
  blender = await blenderMade; mark('Compile the computation between the figures')
  const draw = t => e.draw(t, canvas.width / points[0], points[1], effect)
  draw(0); await Promise.all(waiting)
  return { draw, use: async n => { pipeline(n ? 7 : 6); await Promise.all(waiting); effect = n }, done: () => device.queue.onSubmittedWorkDone() }
}
