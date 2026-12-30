// A trial outside of WgpuMakie: draw only the segments of a 2D line that are on top somewhere along their middle.
//   all     every segment as two triangles, the oldest first
//   chosen  WRITE: each piece no longer than a pixel writes its number into the place of its middle (half a pixel), the largest number stays
//           TEST: a piece gets a bit if it is longer than a pixel or the newest of its place; COUNT, ADD, WRITE_LIST: turn the bits into a list, in the order of the line
//           then the segments of the list are drawn as in `all`
//   strip   Matplotlib's way: follow the line while it stays within half a pixel of a straight line, and draw only the start, the farthest point forward,
//           the farthest one backward and the last point of such a run. Each invocation does this for `CHUNK` points in a row
//   only    `strip` without the drawing
import { create, globals } from 'webgpu'
Object.assign(globalThis, globals)
const gpu = create([]), W = +(process.env.W ?? 3024), H = +(process.env.H ?? 1720), FRAMES = +(process.env.FRAMES ?? 30), PER = 2
const COMMON = `
struct Scene { size: vec2f, shift: vec2f, count: u32, width: f32, markers: u32, entries: u32, crowded: u32, cells: u32, cell: f32, pad: u32 }
@group(0) @binding(0) var<uniform> scene: Scene;
@group(0) @binding(1) var<storage, read> points: array<vec2f>;
fn at(i: u32) -> vec2f { return points[i] + scene.shift; }
fn first_place(i: u32) -> vec2f { return ${PER}f * at(i); }
fn last_place(i: u32) -> vec2f { return ${PER}f * at(select(i + 1, i, scene.markers == 1)); }
fn grid() -> vec2f { return ${PER}f * scene.size; }`
// A piece no longer than a pixel has one place, that of its middle. The table may have fewer entries than there are places: then several places share an
// entry, and a piece is left out only if the newest one of its entry lies in the same place. So a small table leaves out fewer, but never a wrong one.
const PLACES = write => `${COMMON}
@group(0) @binding(2) var<storage, read_write> places: array<${write ? 'atomic<u32>' : 'u32'}>;
${write ? '' : '@group(0) @binding(3) var<storage, read_write> bits: array<u32>;'}
@group(0) @binding(4) var<storage, read_write> covers: array<${write ? 'atomic<u32>' : 'u32'}>;
// A round marker covers the cell of its center whole, because the side of a cell is 0.7 times its radius. A marker is hidden if every cell that it touches
// has a newer one. Like the places, the cells can share entries.
fn cell_at(c: vec2u) -> u32 { return c.y * u32(ceil(scene.size.x / scene.cell)) + c.x; }
fn is_hidden(i: u32) -> bool {
  let p = at(i); let r = 0.5 * scene.width + 0.5;
  let low = vec2u(max(p - r, vec2f(0)) / scene.cell); let high = vec2u(min(p + r, scene.size - 0.01) / scene.cell);
  for (var y = low.y; y <= high.y; y++) { for (var x = low.x; x <= high.x; x++) {
    let cell = cell_at(vec2u(x, y));
    let newest = ${write ? 'atomicLoad(&covers[cell % scene.cells])' : 'covers[cell % scene.cells]'};
    if (newest <= i + 1) { return false; }
    if (scene.crowded == 1 && cell_at(vec2u(at(newest - 1) / scene.cell)) != cell) { return false; }
  } }
  return true;
}
const LONG = 0xffffffffu; const OUTSIDE = 0xfffffffeu;
fn place_of(i: u32) -> u32 {
  let a = first_place(i); let b = last_place(i); let d = abs(b - a);
  if (any(max(a, b) < vec2f(0)) || any(min(a, b) >= grid())) { return OUTSIDE; }
  let p = 0.5 * (a + b);
  if (max(d.x, d.y) > ${PER}f || any(p < vec2f(0)) || any(p >= grid())) { return LONG; }
  return u32(p.y) * u32(grid().x) + u32(p.x);
}
@compute @workgroup_size(64) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  ${write ? `let first = 16 * (64 * (group.y * 4096 + group.x) + local);
  for (var i = first; i < min(first + 16, scene.count); i++) {
    let place = place_of(i); if (place >= OUTSIDE) { continue; }
    if (scene.cells > 0) { let cell = cell_at(vec2u(at(i) / scene.cell)) % scene.cells; if (atomicLoad(&covers[cell]) < i + 1) { atomicMax(&covers[cell], i + 1); } }
    let entry = place % scene.entries;
    if (atomicLoad(&places[entry]) < i + 1) { atomicMax(&places[entry], i + 1); }
  }` : `let word = 64 * (group.y * 4096 + group.x) + local;
  if (32 * word >= scene.count) { return; }
  var own = 0u;
  for (var i = 32 * word; i < min(32 * word + 32, scene.count); i++) {
    let place = place_of(i); if (place == OUTSIDE) { continue; }
    var drawn = place == LONG;
    if (!drawn) { let newest = places[place % scene.entries] - 1; drawn = newest == i || (scene.crowded == 1 && place_of(newest) != place); }
    if (drawn && scene.cells > 0) { drawn = !is_hidden(i); }
    if (drawn) { own |= 1u << (i % 32); }
  }
  bits[word] = own;`}
}`
const CHUNK = +(process.env.CHUNK ?? 128)
const STRIP = `${COMMON}
@group(0) @binding(2) var<storage, read_write> bits: array<u32>;
var<private> own: array<u32, ${CHUNK / 32}>;
fn keep(i: u32) { own[(i % ${CHUNK}) / 32] |= 1u << (i % 32); }
@compute @workgroup_size(64) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  let first = ${CHUNK} * (64 * (group.y * 4096 + group.x) + local);
  // One point more than there are segments. The last point of a chunk is the first one of the next.
  let last = min(first + ${CHUNK}, scene.count);
  if (first > scene.count) { return; }
  keep(first);
  var i = first; var a = at(i);
  while (i < last) {
    var j = i + 1; var q = at(j); let o = q - a; let oo = dot(o, o);
    var ahead = j; var behind = i; var most = oo; var least = 0f;
    while (j < last) {
      let next = at(j + 1); let v = next - a; let along = dot(o, v); let across = o.x * v.y - o.y * v.x;
      if (!(across * across < 0.25 * oo)) { break; }
      j++; q = next;
      if (along > most) { most = along; ahead = j; }
      if (along < least) { least = along; behind = j; }
    }
    if (ahead < first + ${CHUNK}) { keep(ahead); }
    if (behind < first + ${CHUNK}) { keep(behind); }
    if (j < first + ${CHUNK}) { keep(j); }
    i = j; a = q;
  }
  for (var k = 0u; k < ${CHUNK / 32}; k++) { bits[first / 32 + k] = own[k]; }
}`
const LIST = `
@group(0) @binding(0) var<storage, read_write> bits: array<u32>;
@group(0) @binding(1) var<storage, read_write> sums: array<u32>;
@group(0) @binding(2) var<storage, read_write> list: array<u32>;
@group(0) @binding(3) var<storage, read_write> draw: array<u32, 4>;
fn groups() -> u32 { return arrayLength(&bits) / 32; }
@compute @workgroup_size(32) fn count(@builtin(global_invocation_id) id: vec3u) {
  if (id.x >= groups()) { return; }
  var sum = 0u; for (var k = 0u; k < 32; k++) { sum += countOneBits(bits[32 * id.x + k]); }
  sums[id.x] = sum;
}
@compute @workgroup_size(1) fn add() {
  var sum = 0u; for (var k = 0u; k < groups(); k++) { let own = sums[k]; sums[k] = sum; sum += own; }
  draw[0] = 6 * sum; draw[1] = 1;
}
@compute @workgroup_size(32) fn write(@builtin(workgroup_id) id: vec3u, @builtin(local_invocation_index) local: u32) {
  let word = 32 * id.x + local; var place = sums[id.x];
  for (var k = 32 * id.x; k < word; k++) { place += countOneBits(bits[k]); }
  for (var rest = bits[word]; rest != 0; rest &= rest - 1) { list[place] = 32 * word + firstTrailingBit(rest); place++; }
}`
const DRAW = (listed, points = false) => `${COMMON}
${listed ? '@group(0) @binding(2) var<storage, read> list: array<u32>;' : ''}
struct Corner { @builtin(position) at: vec4f, @location(0) within: vec2f, @location(1) @interpolate(flat) length: f32 }
@vertex fn vs(@builtin(vertex_index) v: u32) -> Corner {
  let i = ${listed ? 'list[v / 6]' : 'v / 6'};
  let c = array(0u, 1u, 2u, 2u, 1u, 3u)[v % 6];
  let a = at(i); let b = at(${points ? 'list[v / 6 + 1]' : 'select(i + 1, i, scene.markers == 1)'});
  let length = distance(a, b); let along = select(vec2f(1, 0), (b - a) / length, length > 1e-5); let across = vec2f(-along.y, along.x);
  let half = 0.5 * scene.width + 0.5; let end = f32(c >> 1); let side = f32(c & 1) * 2 - 1;
  let within = vec2f(end * length + (2 * end - 1) * half, side * half);
  let p = a + along * within.x + across * within.y;
  return Corner(vec4f(p.x / scene.size.x * 2 - 1, 1 - p.y / scene.size.y * 2, 0, 1), within, length);
}
@fragment fn fs(in: Corner) -> @location(0) vec4f {
  let beyond = max(max(-in.within.x, in.within.x - in.length), 0);
  let share = clamp(0.5 * scene.width + 0.5 - length(vec2f(beyond, in.within.y)), 0, 1);
  return vec4f(0.1, 0.4, 0.7, 1) * share;
}`
const adapter = await gpu.requestAdapter(), { maxStorageBufferBindingSize, maxBufferSize } = adapter.limits
const device = await adapter.requestDevice({ requiredLimits: { maxStorageBufferBindingSize, maxBufferSize } })
device.lost.then(l => console.log('lost: ' + l.message))
device.addEventListener('uncapturederror', e => { console.log(e.error.message); process.exit(1) })
const S = GPUBufferUsage, buffer = (size, usage) => device.createBuffer({ size: Math.ceil(size / 4) * 4, usage: usage | S.COPY_DST | S.COPY_SRC })
const compute = (code, entryPoint = 'main') => device.createComputePipeline({ layout: 'auto', compute: { module: device.createShaderModule({ code }), entryPoint } })
const over = { srcFactor: 'one', dstFactor: 'one-minus-src-alpha' }
const render = code => { const module = device.createShaderModule({ code }); return device.createRenderPipeline({ layout: 'auto', primitive: { topology: 'triangle-list' }, vertex: { module }, fragment: { module, targets: [{ format: 'rgba8unorm', blend: { color: over, alpha: over } }] } }) }
const pipes = { strip: compute(STRIP), points: render(DRAW(true, true)), put: compute(PLACES(true)), test: compute(PLACES(false)), count: compute(LIST, 'count'), add: compute(LIST, 'add'), write: compute(LIST, 'write'), all: render(DRAW(false)), chosen: render(DRAW(true)) }
const group = (p, ...entries) => device.createBindGroup({ layout: p.getBindGroupLayout(0), entries: entries.map(([binding, b]) => ({ binding, resource: { buffer: b } })) })
const frame = device.createTexture({ size: [W, H], format: 'rgba8unorm', usage: GPUTextureUsage.RENDER_ATTACHMENT }).createView()
const scene = buffer(64, S.UNIFORM), draw = buffer(16, S.STORAGE | S.INDIRECT)
// A walk that turns at each step, by about `step` pixels, over the whole frame. Steps of 0 are points at random places, -1 a cloud around the middle, -2 a noisy sine, as in the times of WgpuMakie.
function points(n, step) { const p = new Float32Array(2 * n); let x = W / 2, y = H / 2
  const normal = () => Math.sqrt(-2 * Math.log(1 - Math.random())) * Math.cos(6.2832 * Math.random())
  for (let i = 0; i < n; i++) { if (step === -3) { x = W * i / n; y = H * (0.5 - 0.3 * Math.sin(20 * i / n)) } else if (step === -4) { x += 0.8 * normal() * 0.7746; y += 0.44 * normal() * 0.7746 } else if (step === -1) { x = W * (0.5 + 0.13 * normal()); y = H * (0.5 + 0.13 * normal()) } else if (step === -2) { x = W * i / n; y = H * (0.5 - 0.3 * Math.sin(20 * i / n) - 0.05 * normal()) } else if (step === 0) { x = Math.random() * W; y = Math.random() * H } else { const a = 6.2832 * Math.random(), l = step * (0.5 + Math.random()); x = Math.min(W - 1, Math.max(1, x + l * Math.cos(a))); y = Math.min(H - 1, Math.max(1, y + l * Math.sin(a))) } p[2 * i] = x; p[2 * i + 1] = y } return p }
// kind:count:step in pixels:width in pixels
for (const c of (process.env.CASES ?? 'line:1000:3:3,line:1000000:0.3:3,line:1000000:3:3,line:1000000:30:3,line:10000000:0.3:3,line:10000000:3:3,line:10000000:30:3,markers:1000000:0:4,markers:10000000:0:4,markers:10000000:0:18').split(',')) {
  const [kind, n, step, width] = c.split(':').map((x, i) => i ? +x : x), markers = kind === 'markers' ? 1 : 0, count = n - 1 + markers
  const data = buffer(8 * n, S.STORAGE); device.queue.writeBuffer(data, 0, points(n, step))
  // An entry for each piece, but not more than there are places.
  const all = PER * PER * W * H, entries = process.env.FULL ? all : Math.min(count, all), places = buffer(4 * entries, S.STORAGE)
  const side = 0.7 * (width / 2 - 0.5), cells = markers && process.env.COVER !== '0' && side > 0.5 ? Math.min(count, Math.ceil(W / side) * Math.ceil(H / side)) : 0, covers = buffer(4 * Math.max(cells, 1), S.STORAGE)
  const words = 32 * Math.ceil((count + 1) / 1024), bits = buffer(4 * words, S.STORAGE), sums = buffer(4 * words / 32, S.STORAGE), list = buffer(4 * count + 4, S.STORAGE)
  const g = { strip: group(pipes.strip, [0, scene], [1, data], [2, bits]), points: group(pipes.points, [0, scene], [1, data], [2, list]), put: group(pipes.put, [0, scene], [1, data], [2, places], [4, covers]), test: group(pipes.test, [0, scene], [1, data], [2, places], [3, bits], [4, covers]), count: group(pipes.count, [0, bits], [1, sums]), add: group(pipes.add, [0, bits], [1, sums], [3, draw]), write: group(pipes.write, [0, bits], [1, sums], [2, list]), all: group(pipes.all, [0, scene], [1, data]), chosen: group(pipes.chosen, [0, scene], [1, data], [2, list]) }
  const ask = k => { device.queue.writeBuffer(scene, 0, new Float32Array([W, H, k % 7, k % 5])); device.queue.writeBuffer(scene, 16, new Uint32Array([count])); device.queue.writeBuffer(scene, 20, new Float32Array([width])); device.queue.writeBuffer(scene, 24, new Uint32Array([markers, entries, entries < all ? 1 : 0, cells])); device.queue.writeBuffer(scene, 40, new Float32Array([side])) }
  const run = way => { const e = device.createCommandEncoder()
    if (way !== 'all') { const strips = way === 'strip' || way === 'only'; if (!strips) { e.clearBuffer(places); e.clearBuffer(covers) } const p = e.beginComputePass(), go = (k, x, y = 1) => { p.setPipeline(pipes[k]); p.setBindGroup(0, g[k]); p.dispatchWorkgroups(x, y) }, wide = m => [Math.min(m, 4096), Math.ceil(m / 4096)]
      if (strips) { go('strip', ...wide(Math.ceil((count + 1) / 64 / CHUNK))) } else { go('put', ...wide(Math.ceil(count / 1024))); go('test', ...wide(Math.ceil(count / 2048))) } go('count', Math.ceil(words / 1024)); go('add', 1); go('write', words / 32); p.end() }
    const r = e.beginRenderPass({ colorAttachments: [{ view: frame, loadOp: 'clear', storeOp: 'store', clearValue: [1, 1, 1, 1] }] })
    if (way === 'all') { r.setPipeline(pipes.all); r.setBindGroup(0, g.all); r.draw(6 * count) }
    if (way === 'chosen') { r.setPipeline(pipes.chosen); r.setBindGroup(0, g.chosen); r.drawIndirect(draw, 0) }
    if (way === 'strip') { r.setPipeline(pipes.points); r.setBindGroup(0, g.points); r.drawIndirect(draw, 0) }
    r.end(); device.queue.submit([e.finish()]) }
  const out = { case: c, tableMB: +(4 * (entries + cells) / 1e6).toFixed(2) }
  for (const round of [1, 2]) for (const way of (process.env.WAYS ?? 'all,choose,chosen').split(',')) { const t = []
    for (let k = -3; k < FRAMES; k++) { ask(k + 3); const s = performance.now(); run(way); await device.queue.onSubmittedWorkDone(); if (k >= 0) t.push(performance.now() - s) }
    t.sort((a, b) => a - b); (out[way] ??= []).push(+t[t.length >> 1].toFixed(1)) }
  const read = device.createBuffer({ size: 16, usage: S.MAP_READ | S.COPY_DST }), e = device.createCommandEncoder(); e.copyBufferToBuffer(draw, 0, read, 0, 16); device.queue.submit([e.finish()])
  await read.mapAsync(GPUMapMode.READ); out.kept = new Uint32Array(read.getMappedRange())[0] / 6; out.keptPerPixel = +(out.kept / W / H).toFixed(2); out.keptShare = +(out.kept / count).toFixed(3)
  console.log(JSON.stringify(out)); for (const b of [data, places, covers, bits, sums, list]) b.destroy()
}
process.exit(0)
