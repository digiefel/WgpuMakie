// A trial outside of WgpuMakie: draw only the segments of a 2D line that are on top somewhere along their middle.
//   all     every segment as two triangles, the oldest first
//   chosen  WRITE: each segment writes its number into the places along its middle (half a pixel each), the largest number stays
//           TEST: a segment that finds its own number in a place gets a bit; COUNT, ADD, WRITE_LIST: turn the bits into a list, in the order of the line
//           then the segments of the list are drawn as in `all`
//   choose  the same without the drawing
import { create, globals } from 'webgpu'
Object.assign(globalThis, globals)
const gpu = create([]), W = +(process.env.W ?? 3024), H = +(process.env.H ?? 1720), FRAMES = +(process.env.FRAMES ?? 30), PER = 2
const COMMON = `
struct Scene { size: vec2f, shift: vec2f, count: u32, width: f32, markers: u32, pad: u32 }
@group(0) @binding(0) var<uniform> scene: Scene;
@group(0) @binding(1) var<storage, read> points: array<vec2f>;
fn at(i: u32) -> vec2f { return points[i] + scene.shift; }
fn first_place(i: u32) -> vec2f { return ${PER}f * at(i); }
fn last_place(i: u32) -> vec2f { return ${PER}f * at(select(i + 1, i, scene.markers == 1)); }
fn grid() -> vec2f { return ${PER}f * scene.size; }`
const PLACES = write => `${COMMON}
@group(0) @binding(2) var<storage, read_write> places: array<${write ? 'atomic<u32>' : 'u32'}>;
${write ? '' : '@group(0) @binding(3) var<storage, read_write> bits: array<u32>;'}
fn is_on_top(i: u32) -> bool {
  let a = first_place(i); let b = last_place(i); let d = b - a;
  if (any(max(a, b) < vec2f(0)) || any(min(a, b) >= grid())) { return false; }
  let steps = max(1, ceil(max(abs(d.x), abs(d.y))));
  let columns = u32(grid().x);
  for (var k = 0.5; k < steps; k += 1) {
    let p = a + d * (k / steps);
    if (any(p < vec2f(0)) || any(p >= grid())) { continue; }
    let place = u32(p.y) * columns + u32(p.x);
    ${write ? 'if (atomicLoad(&places[place]) < i + 1) { atomicMax(&places[place], i + 1); }' : 'if (places[place] == i + 1) { return true; }'}
  }
  return false;
}
@compute @workgroup_size(64) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  ${write ? `let first = 16 * (64 * (group.y * 4096 + group.x) + local);
  for (var i = first; i < min(first + 16, scene.count); i++) { _ = is_on_top(i); }` : `let word = 64 * (group.y * 4096 + group.x) + local;
  if (32 * word >= scene.count) { return; }
  var own = 0u;
  for (var i = 32 * word; i < min(32 * word + 32, scene.count); i++) { if (is_on_top(i)) { own |= 1u << (i % 32); } }
  bits[word] = own;`}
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
const DRAW = listed => `${COMMON}
${listed ? '@group(0) @binding(2) var<storage, read> list: array<u32>;' : ''}
struct Corner { @builtin(position) at: vec4f, @location(0) within: vec2f, @location(1) @interpolate(flat) length: f32 }
@vertex fn vs(@builtin(vertex_index) v: u32) -> Corner {
  let i = ${listed ? 'list[v / 6]' : 'v / 6'};
  let c = array(0u, 1u, 2u, 2u, 1u, 3u)[v % 6];
  let a = at(i); let b = at(select(i + 1, i, scene.markers == 1));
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
device.addEventListener('uncapturederror', e => { console.log(e.error.message); process.exit(1) })
const S = GPUBufferUsage, buffer = (size, usage) => device.createBuffer({ size: Math.ceil(size / 4) * 4, usage: usage | S.COPY_DST | S.COPY_SRC })
const compute = (code, entryPoint = 'main') => device.createComputePipeline({ layout: 'auto', compute: { module: device.createShaderModule({ code }), entryPoint } })
const over = { srcFactor: 'one', dstFactor: 'one-minus-src-alpha' }
const render = code => { const module = device.createShaderModule({ code }); return device.createRenderPipeline({ layout: 'auto', primitive: { topology: 'triangle-list' }, vertex: { module }, fragment: { module, targets: [{ format: 'rgba8unorm', blend: { color: over, alpha: over } }] } }) }
const pipes = { put: compute(PLACES(true)), test: compute(PLACES(false)), count: compute(LIST, 'count'), add: compute(LIST, 'add'), write: compute(LIST, 'write'), all: render(DRAW(false)), chosen: render(DRAW(true)) }
const group = (p, ...entries) => device.createBindGroup({ layout: p.getBindGroupLayout(0), entries: entries.map(([binding, b]) => ({ binding, resource: { buffer: b } })) })
const frame = device.createTexture({ size: [W, H], format: 'rgba8unorm', usage: GPUTextureUsage.RENDER_ATTACHMENT }).createView()
const scene = buffer(32, S.UNIFORM), places = buffer(4 * PER * PER * W * H, S.STORAGE), draw = buffer(16, S.STORAGE | S.INDIRECT)
// A walk that turns at each step, by about `step` pixels, over the whole frame. Steps of 0 are points at random places.
function points(n, step) { const p = new Float32Array(2 * n); let x = W / 2, y = H / 2
  for (let i = 0; i < n; i++) { if (step === 0) { x = Math.random() * W; y = Math.random() * H } else { const a = 6.2832 * Math.random(), l = step * (0.5 + Math.random()); x = Math.min(W - 1, Math.max(1, x + l * Math.cos(a))); y = Math.min(H - 1, Math.max(1, y + l * Math.sin(a))) } p[2 * i] = x; p[2 * i + 1] = y } return p }
// kind:count:step in pixels:width in pixels
for (const c of (process.env.CASES ?? 'line:1000:3:3,line:1000000:0.3:3,line:1000000:3:3,line:1000000:30:3,line:10000000:0.3:3,line:10000000:3:3,line:10000000:30:3,markers:1000000:0:4,markers:10000000:0:4,markers:10000000:0:18').split(',')) {
  const [kind, n, step, width] = c.split(':').map((x, i) => i ? +x : x), markers = kind === 'markers' ? 1 : 0, count = n - 1 + markers
  const data = buffer(8 * n, S.STORAGE); device.queue.writeBuffer(data, 0, points(n, step))
  const words = 32 * Math.ceil(count / 1024), bits = buffer(4 * words, S.STORAGE), sums = buffer(4 * words / 32, S.STORAGE), list = buffer(4 * Math.min(count, PER * PER * W * H), S.STORAGE)
  const g = { put: group(pipes.put, [0, scene], [1, data], [2, places]), test: group(pipes.test, [0, scene], [1, data], [2, places], [3, bits]), count: group(pipes.count, [0, bits], [1, sums]), add: group(pipes.add, [0, bits], [1, sums], [3, draw]), write: group(pipes.write, [0, bits], [1, sums], [2, list]), all: group(pipes.all, [0, scene], [1, data]), chosen: group(pipes.chosen, [0, scene], [1, data], [2, list]) }
  const ask = k => { device.queue.writeBuffer(scene, 0, new Float32Array([W, H, k % 7, k % 5])); device.queue.writeBuffer(scene, 16, new Uint32Array([count])); device.queue.writeBuffer(scene, 20, new Float32Array([width])); device.queue.writeBuffer(scene, 24, new Uint32Array([markers])) }
  const run = way => { const e = device.createCommandEncoder()
    if (way !== 'all') { e.clearBuffer(places); const p = e.beginComputePass(), go = (k, x, y = 1) => { p.setPipeline(pipes[k]); p.setBindGroup(0, g[k]); p.dispatchWorkgroups(x, y) }, wide = m => [Math.min(m, 4096), Math.ceil(m / 4096)]
      go('put', ...wide(Math.ceil(count / 1024))); go('test', ...wide(Math.ceil(count / 2048))); go('count', Math.ceil(words / 1024)); go('add', 1); go('write', words / 32); p.end() }
    const r = e.beginRenderPass({ colorAttachments: [{ view: frame, loadOp: 'clear', storeOp: 'store', clearValue: [1, 1, 1, 1] }] })
    if (way === 'all') { r.setPipeline(pipes.all); r.setBindGroup(0, g.all); r.draw(6 * count) }
    if (way === 'chosen') { r.setPipeline(pipes.chosen); r.setBindGroup(0, g.chosen); r.drawIndirect(draw, 0) }
    r.end(); device.queue.submit([e.finish()]) }
  const out = { case: c }
  for (const round of [1, 2]) for (const way of ['all', 'choose', 'chosen']) { const t = []
    for (let k = -3; k < FRAMES; k++) { ask(k + 3); const s = performance.now(); run(way); await device.queue.onSubmittedWorkDone(); if (k >= 0) t.push(performance.now() - s) }
    t.sort((a, b) => a - b); (out[way] ??= []).push(+t[t.length >> 1].toFixed(1)) }
  const read = device.createBuffer({ size: 16, usage: S.MAP_READ | S.COPY_DST }), e = device.createCommandEncoder(); e.copyBufferToBuffer(draw, 0, read, 0, 16); device.queue.submit([e.finish()])
  await read.mapAsync(GPUMapMode.READ); out.kept = new Uint32Array(read.getMappedRange())[0] / 6; out.keptShare = +(out.kept / count).toFixed(3)
  console.log(JSON.stringify(out)); for (const b of [data, bits, sums, list]) b.destroy()
}
process.exit(0)
