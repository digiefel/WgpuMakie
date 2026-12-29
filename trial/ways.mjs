// A trial outside of WgpuMakie: three ways to draw opaque 3D lines with WebGPU.
//
//   rectangles    a strip of two triangles for each segment, hard edges, one sample per pixel
//   thin          the card's own 1-pixel lines write the number of their segment, with the depth test. Then one triangle over the frame:
//                 each pixel reads the numbers around it, and calculates its distance to those segments and the share of it that they cover
//   thin-coarse   the same, and a texture of a quarter of the size says where no line is near, so that most empty pixels read 4 texels
//   thin-tiles    the same, and a computation lists the tiles of 16 x 16 pixels with a line near, so that only those are visited
//
// `openWays(gpu, options)` returns an object that draws a frame into a texture and reads it back.

const COMMON = `
struct Scene { m: mat4x4f, size: vec2f, width: f32, unit: f32, per_line: u32, mode: u32, lines: u32, reach: i32, period: f32, filled: f32 }
@group(0) @binding(0) var<uniform> scene: Scene;
@group(0) @binding(1) var<storage, read> points: array<f32>;
// How far a place is from the nearest dash, in periods: 0 inside of a dash. The argument is the length of the line up to the place.
fn to_dash(length: f32) -> f32 {
  let phase = fract(length / scene.period);
  return max(0, min(phase - scene.filled, 1 - phase));
}
// The same with a sign: below 0 inside of a dash, as far as its nearer end is.
fn to_dash_end(length: f32) -> f32 {
  let phase = fract(length / scene.period);
  return select(min(phase - scene.filled, 1 - phase), -min(phase, scene.filled - phase), phase < scene.filled);
}
fn point(i: u32) -> vec3f { return vec3f(points[3 * i], points[3 * i + 1], points[3 * i + 2]); }
fn clip(p: vec3f) -> vec4f { return scene.m * vec4f(p, 1); }
fn pixels(c: vec4f) -> vec2f { return (vec2f(c.x, -c.y) / c.w * 0.5 + 0.5) * scene.size; }
// The color of point i: one color for each line, or all colors along each line.
fn color(i: u32, along: f32) -> vec3f {
  let line = f32(i / scene.per_line);
  var hue = line * 0.381966 + 0.55;
  if (scene.mode == 1) { hue += (f32(i % scene.per_line) + along) / f32(scene.per_line); }
  let k = fract(vec3f(hue) + vec3f(0, 2.0 / 3, 1.0 / 3)) * 6;
  return 0.15 + 0.7 * clamp(abs(k - 3) - 1, vec3f(0), vec3f(1));
}`

const RECTANGLES = `${COMMON}
struct Corner { @builtin(position) at: vec4f, @location(0) within: vec2f, @location(1) @interpolate(flat) length: f32, @location(2) @interpolate(flat) i: u32 }
@group(0) @binding(2) var<storage, read> lengths: array<f32>;
@vertex fn vs(@builtin(vertex_index) v: u32, @builtin(instance_index) i: u32) -> Corner {
  var out: Corner;
  out.at = vec4f(2, 2, 2, 1);
  if (i % scene.per_line == scene.per_line - 1) { return out; }
  let a = clip(point(i)); let b = clip(point(i + 1));
  let pa = pixels(a); let pb = pixels(b);
  let length = distance(pa, pb);
  let along = select(vec2f(1, 0), (pb - pa) / length, length > 1e-5);
  let across = vec2f(-along.y, along.x);
  let half = 0.5 * scene.width;
  let side = f32(v & 1) * 2 - 1; let end = f32(v >> 1);
  let within = vec2f(end * length + (2 * end - 1) * half, side * half);
  let p = pa + along * within.x + across * within.y;
  out.at = vec4f(p.x / scene.size.x * 2 - 1, 1 - p.y / scene.size.y * 2, mix(a.z / a.w, b.z / b.w, end), 1);
  out.within = within; out.length = length; out.i = i;
  return out;
}
@fragment fn fs(in: Corner) -> @location(0) vec4f {
  let beyond = max(max(-in.within.x, in.within.x - in.length), 0);
  if (beyond * beyond + in.within.y * in.within.y > 0.25 * scene.width * scene.width) { discard; }
  let along = clamp(in.within.x / max(in.length, 1e-5), 0, 1);
  if (scene.period > 0 && to_dash(mix(lengths[in.i], lengths[in.i + 1], along)) > 0) { discard; }
  return vec4f(color(in.i, along), 1);
}`

const THIN = `${COMMON}
struct Corner { @builtin(position) at: vec4f, @location(0) @interpolate(flat) i: u32, @location(1) length: f32 }
@vertex fn vs(@location(0) p: vec3f, @location(1) length: f32, @builtin(vertex_index) v: u32) -> Corner { return Corner(clip(p), v + 1, length); }
// The gap between two dashes stays empty, so that the pixel keeps what lies behind.
@fragment fn fs(in: Corner) -> @location(0) u32 {
  if (scene.period > 0 && to_dash(in.length) > 0) { discard; }
  return in.i;
}`

const TRIANGLE = `@vertex fn vs(@builtin(vertex_index) v: u32) -> @builtin(position) vec4f { return vec4f(vec2f(f32(v & 1), f32(v >> 1)) * 4 - 1, 0, 1); }`

// Whether any of the 4 x 4 pixels has a segment.
const COARSE = `${TRIANGLE}
@group(0) @binding(0) var numbers: texture_2d<u32>;
@fragment fn fs(@builtin(position) at: vec4f) -> @location(0) u32 {
  let first = vec2i(at.xy) * 4;
  var any = 0u;
  for (var y = 0; y < 4; y++) { for (var x = 0; x < 4; x++) { any |= textureLoad(numbers, first + vec2i(x, y), 0).x; } }
  return min(any, 1u);
}`

// Give the lines their width.
// The tiles of 16 x 16 pixels that have a segment within reach, for the widening pass: their count goes into the draw command.
const TILES = `${COMMON}
@group(0) @binding(2) var coarse: texture_2d<u32>;
@group(0) @binding(3) var<storage, read_write> list: array<u32>;
@group(0) @binding(4) var<storage, read_write> command: array<atomic<u32>, 4>;
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) id: vec3u) {
  let tiles = vec2u(ceil(scene.size / 16));
  if (any(id.xy >= tiles)) { return; }
  let reach = (scene.reach + 3) / 4;
  let first = vec2i(id.xy) * 4;
  var near = 0u;
  for (var y = -reach; y < 4 + reach; y++) { for (var x = -reach; x < 4 + reach; x++) { near |= textureLoad(coarse, first + vec2i(x, y), 0).x; } }
  if (near != 0) { list[atomicAdd(&command[1], 1u)] = id.y * tiles.x + id.x; }
}`

const WIDEN = `${COMMON}
//#if TILES
@group(0) @binding(5) var<storage, read> list: array<u32>;
@vertex fn vs(@builtin(vertex_index) v: u32, @builtin(instance_index) i: u32) -> @builtin(position) vec4f {
  let tiles = u32(ceil(scene.size.x / 16));
  let corner = 16 * (vec2f(f32(list[i] % tiles), f32(list[i] / tiles)) + vec2f(f32(v & 1), f32(v >> 1)));
  return vec4f(corner.x / scene.size.x * 2 - 1, 1 - corner.y / scene.size.y * 2, 0, 1);
}
//#else
${TRIANGLE}
//#end
@group(0) @binding(2) var numbers: texture_2d<u32>;
@group(0) @binding(4) var<storage, read> lengths: array<f32>;
//#if COARSE
@group(0) @binding(3) var coarse: texture_2d<u32>;
//#end
const MOST = 12;
@fragment fn fs(@builtin(position) at: vec4f) -> @location(0) vec4f {
  let own = vec2i(at.xy);
  let reach = scene.reach;
  //#if COARSE
  let low = (own - reach) >> vec2u(2); let high = (own + reach) >> vec2u(2);
  var near = 0u;
  for (var y = low.y; y <= high.y; y++) { for (var x = low.x; x <= high.x; x++) { near |= textureLoad(coarse, vec2i(x, y), 0).x; } }
  if (near == 0) { return vec4f(0); }
  //#end
  var found: array<u32, MOST>;
  var seen: array<u32, MOST>;
  var shares: array<f32, MOST>;
  var depths: array<f32, MOST>;
  var alongs: array<f32, MOST>;
  var count = 0;
  var last = 0u;
  for (var y = -reach; y <= reach; y++) {
    for (var x = -reach; x <= reach; x++) {
      let number = textureLoad(numbers, own + vec2i(x, y), 0).x;
      if (number == 0 || number == last) { continue; }
      last = number;
      var known = false;
      for (var k = 0; k < count; k++) { known = known || seen[k] == number; }
      if (known || count == MOST) { continue; }
      // The segment and its neighbours along the line count as one piece: of segments shorter than a pixel, the card writes only some.
      var share = 0.0; var depth = 0.0; var along = 0.0; var best = number;
      for (var j = -NEIGHBOURS; j <= NEIGHBOURS; j++) {
        let segment = i32(number) - 1 + j;
        if (segment < 0 || u32(segment) / scene.per_line != (number - 1) / scene.per_line || u32(segment) % scene.per_line == scene.per_line - 1) { continue; }
        let a = clip(point(u32(segment))); let b = clip(point(u32(segment) + 1));
        let pa = pixels(a); let pb = pixels(b);
        let d = pb - pa;
        let t = clamp(dot(at.xy - pa, d) / max(dot(d, d), 1e-10), 0, 1);
        var s = clamp(0.5 * scene.width + 0.5 - distance(at.xy, pa + t * d), 0, min(1, scene.width));
        if (scene.period > 0) {
          // The end of a dash is straight and has a soft edge of one pixel.
          let start = lengths[u32(segment)]; let stop = lengths[u32(segment) + 1];
          let away = to_dash_end(mix(start, stop, t)) * scene.period * length(d) / max(stop - start, 1e-10);
          s *= clamp(0.5 - away, 0, 1);
        }
        if (s > share) { share = s; depth = mix(a.w, b.w, t); along = t; best = u32(segment) + 1; }
      }
      if (share <= 0) { continue; }
      seen[count] = number; found[count] = best; shares[count] = share; depths[count] = depth; alongs[count] = along;
      count++;
    }
  }
  if (count == 0) { return vec4f(0); }
  // From the nearest segment to the farthest: each one covers its share of what the nearer ones left. Segments that follow each other along
  // the line count as one, so that a joint doesn't get its color twice.
  var out = vec4f(0);
  for (var round = 0; round < count && out.a < 0.998; round++) {
    var first = -1;
    for (var k = 0; k < count; k++) { if (shares[k] > 0 && (first < 0 || depths[k] < depths[first])) { first = k; } }
    if (first < 0) { break; }
    let number = i32(found[first]);
    var most = first;
    for (var k = 0; k < count; k++) { if (abs(i32(found[k]) - number) <= JOINED && shares[k] > shares[most]) { most = k; } }
    let share = shares[most];
    let shown = most;
    for (var k = 0; k < count; k++) { if (abs(i32(found[k]) - number) <= JOINED) { shares[k] = 0; } }
    out += (1 - out.a) * vec4f(color(found[shown] - 1, alongs[shown]) * share, share);
  }
  return out;
}`

const only = (code, coarse, tiles = false) => code.replace(/\/\/#if TILES\n([\s\S]*?)\/\/#else\n([\s\S]*?)\/\/#end\n/g, tiles ? '$1' : '$2').replace(/\/\/#if COARSE\n([\s\S]*?)\/\/#end\n/g, coarse ? '$1' : '')

function camera(angle, width, height) {
  const eye = [3 * Math.sin(angle), 1.1, 3 * Math.cos(angle)], f = 1 / Math.tan(20 * Math.PI / 180), near = 0.5, far = 10
  const norm = v => { const l = Math.hypot(...v); return v.map(x => x / l) }, cross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]
  const z = norm(eye), x = norm(cross([0, 1, 0], z)), y = cross(z, x), dot = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
  // Rows of the view matrix, then the projection with a depth from 0 to 1.
  const view = [[...x, -dot(x, eye)], [...y, -dot(y, eye)], [...z, -dot(z, eye)], [0, 0, 0, 1]]
  const proj = [[f * height / width, 0, 0, 0], [0, f, 0, 0], [0, 0, far / (near - far), near * far / (near - far)], [0, 0, -1, 0]]
  const m = new Float32Array(16)
  for (let r = 0; r < 4; r++) for (let c = 0; c < 4; c++) m[4 * c + r] = proj[r][0] * view[0][c] + proj[r][1] * view[1][c] + proj[r][2] * view[2][c] + proj[r][3] * view[3][c]
  return { m, unit: 2 / (height * f) }
}

export async function openWays(gpu, { points, perLine, width, height, lineWidth, mode = 1, ways, neighbours = 0, period = 0, filled = 0.6, background = [1, 1, 1, 1] }) {
  const adapter = await gpu.requestAdapter(), { maxStorageBufferBindingSize, maxBufferSize } = adapter.limits
  const device = await adapter.requestDevice({ requiredLimits: { maxStorageBufferBindingSize, maxBufferSize } }), errors = []
  device.addEventListener('uncapturederror', e => errors.push(e.error.message))
  const count = points.length / 3, lines = count / perLine, format = 'rgba8unorm'
  const data = device.createBuffer({ size: points.byteLength, usage: GPUBufferUsage.STORAGE | GPUBufferUsage.VERTEX | GPUBufferUsage.COPY_DST })
  device.queue.writeBuffer(data, 0, points)
  const lengths = new Float32Array(count)
  for (let i = 1; i < count; i++) lengths[i] = i % perLine === 0 ? 0 : lengths[i - 1] + Math.hypot(points[3 * i] - points[3 * i - 3], points[3 * i + 1] - points[3 * i - 2], points[3 * i + 2] - points[3 * i - 1])
  const along = device.createBuffer({ size: lengths.byteLength, usage: GPUBufferUsage.STORAGE | GPUBufferUsage.VERTEX | GPUBufferUsage.COPY_DST })
  device.queue.writeBuffer(along, 0, lengths)
  const scene = device.createBuffer({ size: 112, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST })
  const texture = (f, w = width, h = height, usage = GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_SRC) => device.createTexture({ size: [w, h], format: f, usage })
  const frame = texture(format), depth = texture('depth32float').createView(), numbers = texture('r32uint').createView()
  const coarse = texture('r32uint', Math.ceil(width / 4), Math.ceil(height / 4)).createView()
  const tilesX = Math.ceil(width / 16), tilesY = Math.ceil(height / 16)
  const list = device.createBuffer({ size: 4 * tilesX * tilesY, usage: GPUBufferUsage.STORAGE })
  const command = device.createBuffer({ size: 16, usage: GPUBufferUsage.STORAGE | GPUBufferUsage.INDIRECT | GPUBufferUsage.COPY_DST })
  const module = code => device.createShaderModule({ code })
  const pipeline = (code, { topology = 'triangle-strip', target = format, depthed = false, vertex = false, blend }) => device.createRenderPipelineAsync({
    layout: 'auto', primitive: { topology },
    vertex: { module: module(code), buffers: vertex ? [{ arrayStride: 12, attributes: [{ shaderLocation: 0, offset: 0, format: 'float32x3' }] }, { arrayStride: 4, attributes: [{ shaderLocation: 1, offset: 0, format: 'float32' }] }] : [] },
    fragment: { module: module(code), targets: [{ format: target, blend }] },
    depthStencil: depthed ? { format: 'depth32float', depthWriteEnabled: true, depthCompare: 'less' } : undefined,
  })
  const group = (p, entries) => device.createBindGroup({ layout: p.getBindGroupLayout(0), entries: entries.map(([binding, resource]) => ({ binding, resource })) })
  const over = { color: { srcFactor: 'one', dstFactor: 'one-minus-src-alpha' }, alpha: { srcFactor: 'one', dstFactor: 'one-minus-src-alpha' } }
  const made = {}
  const depthAttachment = { view: depth, depthClearValue: 1, depthLoadOp: 'clear', depthStoreOp: 'discard' }
  const clear = { loadOp: 'clear', storeOp: 'store', clearValue: background }
  for (const way of ways) {
    if (way === 'rectangles') {
      const p = await pipeline(RECTANGLES, { depthed: true }), g = group(p, [[0, { buffer: scene }], [1, { buffer: data }], [2, { buffer: along }]])
      made[way] = e => {
        const pass = e.beginRenderPass({ colorAttachments: [{ view: frame.createView(), ...clear }], depthStencilAttachment: depthAttachment })
        pass.setPipeline(p); pass.setBindGroup(0, g); pass.draw(4, count); pass.end()
      }
    } else {
      // `parts-1` and `parts-2` draw only the first one or two steps, to see what each costs.
      const isTiles = way === 'thin-tiles', isCoarse = way === 'thin-coarse' || isTiles || way === 'parts-2', isWhole = way.startsWith('thin')
      const thin = await pipeline(THIN, { topology: 'line-strip', target: 'r32uint', depthed: true, vertex: true }), thinGroup = group(thin, [[0, { buffer: scene }]])
      const small = isCoarse && await pipeline(COARSE, { target: 'r32uint' }), smallGroup = isCoarse && group(small, [[0, numbers]])
      const widen = await pipeline(only(WIDEN, isCoarse, isTiles).replaceAll('NEIGHBOURS', String(neighbours)).replaceAll('JOINED', String(3 + 2 * neighbours)), { blend: over })
      const widenGroup = group(widen, [[0, { buffer: scene }], [1, { buffer: data }], [2, numbers], [4, { buffer: along }], ...(isCoarse ? [[3, coarse]] : []), ...(isTiles ? [[5, { buffer: list }]] : [])])
      const choose = isTiles && await device.createComputePipelineAsync({ layout: 'auto', compute: { module: module(TILES) } })
      const chooseGroup = isTiles && group(choose, [[0, { buffer: scene }], [2, coarse], [3, { buffer: list }], [4, { buffer: command }]])
      made[way] = e => {
        let pass = e.beginRenderPass({ colorAttachments: [{ view: numbers, loadOp: 'clear', storeOp: 'store', clearValue: [0, 0, 0, 0] }], depthStencilAttachment: depthAttachment })
        pass.setPipeline(thin); pass.setBindGroup(0, thinGroup); pass.setVertexBuffer(0, data); pass.setVertexBuffer(1, along)
        for (let l = 0; l < lines; l++) pass.draw(perLine, 1, l * perLine)
        pass.end()
        if (isCoarse) {
          pass = e.beginRenderPass({ colorAttachments: [{ view: coarse, loadOp: 'clear', storeOp: 'store', clearValue: [0, 0, 0, 0] }] })
          pass.setPipeline(small); pass.setBindGroup(0, smallGroup); pass.draw(3); pass.end()
        }
        if (isTiles) {
          device.queue.writeBuffer(command, 0, new Uint32Array([4, 0, 0, 0]))
          pass = e.beginComputePass(); pass.setPipeline(choose); pass.setBindGroup(0, chooseGroup)
          pass.dispatchWorkgroups(Math.ceil(tilesX / 8), Math.ceil(tilesY / 8)); pass.end()
        }
        pass = e.beginRenderPass({ colorAttachments: [{ view: frame.createView(), ...clear }] })
        if (isWhole) { pass.setPipeline(widen); pass.setBindGroup(0, widenGroup); if (isTiles) pass.drawIndirect(command, 0); else pass.draw(3) }
        pass.end()
      }
    }
  }
  let way
  return {
    errors, use(w) { way = made[w] }, done: () => device.queue.onSubmittedWorkDone(),
    look(angle) {
      const { m, unit } = camera(angle, width, height), bytes = new ArrayBuffer(112), v = new DataView(bytes)
      new Float32Array(bytes, 0, 16).set(m)
      v.setFloat32(64, width, true); v.setFloat32(68, height, true); v.setFloat32(72, lineWidth, true); v.setFloat32(76, unit, true)
      v.setUint32(80, perLine, true); v.setUint32(84, mode, true); v.setUint32(88, lines, true); v.setInt32(92, Math.ceil(0.5 * lineWidth + 0.5), true); v.setFloat32(96, period, true); v.setFloat32(100, filled, true)
      device.queue.writeBuffer(scene, 0, bytes)
    },
    draw() { const e = device.createCommandEncoder(); way(e); device.queue.submit([e.finish()]) },
    async read() {
      const row = Math.ceil(4 * width / 256) * 256, buffer = device.createBuffer({ size: row * height, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ })
      const e = device.createCommandEncoder(); e.copyTextureToBuffer({ texture: frame }, { buffer, bytesPerRow: row }, [width, height]); device.queue.submit([e.finish()])
      await buffer.mapAsync(GPUMapMode.READ)
      const all = new Uint8Array(buffer.getMappedRange()), out = new Uint8Array(4 * width * height)
      for (let y = 0; y < height; y++) out.set(all.subarray(y * row, y * row + 4 * width), 4 * y * width)
      buffer.unmap(); buffer.destroy()
      return out
    },
    close() { data.destroy(); along.destroy(); frame.destroy() },
  }
}

// `lines` curves of `perLine` points each: knots around a ring, with noise of the size `noise`.
export function knots(lines, perLine, noise) {
  let s = 12345
  const random = () => { s = (s + 0x6D2B79F5) | 0; let t = Math.imul(s ^ (s >>> 15), 1 | s); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296 }
  const out = new Float32Array(3 * lines * perLine)
  for (let l = 0; l < lines; l++) {
    const p = 2 + (l % 3), q = 3 + 2 * (l % 4) + (l > 3 ? 1 : 0), phase = l * 0.7, size = 1 - 0.06 * l
    for (let i = 0; i < perLine; i++) {
      const t = 2 * Math.PI * i / (perLine - 1), r = 2 + Math.cos(q * t + phase), k = 3 * (l * perLine + i)
      out[k] = size * r * Math.cos(p * t) / 3 + noise * (random() - 0.5)
      out[k + 1] = size * Math.sin(q * t + phase) / 3 + noise * (random() - 0.5)
      out[k + 2] = size * r * Math.sin(p * t) / 3 + noise * (random() - 0.5)
    }
  }
  return out
}
