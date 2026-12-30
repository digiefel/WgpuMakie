// {"figures":["random-walk/line-desktop.html","random-walk/line-phone.html"],"parts":["animation","camera_flat","camera_numbers","dashes","large","lines","moments","order","requests","shapes","smoothing","translate_flat","transparency","triangles","zoom_flat"]}

const U = GPUBufferUsage, FORMATS = [null, 'rgba8unorm', 'depth32float', 'r32float', 'r32uint', 'rg32uint', 'rgba16float', 'stencil8', 'depth24plus-stencil8', 'r8unorm']
const over = { srcFactor: 'one', dstFactor: 'one-minus-src-alpha' }, sum = { srcFactor: 'one', dstFactor: 'one' }, under = { srcFactor: 'one-minus-dst-alpha', dstFactor: 'one' }, keep = { srcFactor: 'zero', dstFactor: 'one' }, empty = { srcFactor: 'zero', dstFactor: 'zero' }, through = { srcFactor: 'zero', dstFactor: 'one-minus-src' }
const TAKES_TURNS = 0x10000, ONE_FRAME = 0x10000, ONE_PASS = 0x20000
const BLENDS = [undefined, { color: over, alpha: over }, { color: sum, alpha: sum }, { color: under, alpha: under }, { color: empty, alpha: empty }, { color: through, alpha: through }, { color: over, alpha: empty }, { color: over, alpha: keep }]
const COUNTS_DOWN = { compare: 'less', passOp: 'decrement-clamp' }
const COUNTERS = { 3: COUNTS_DOWN, 4: { compare: 'equal' }, 5: COUNTS_DOWN, 6: COUNTS_DOWN, 7: COUNTS_DOWN }
const READS = [
{ buffer: { type: 'uniform' } }, { buffer: { type: 'read-only-storage' } }, { buffer: { type: 'storage' } }, { texture: {} },
{ texture: { sampleType: 'depth' } }, { texture: { sampleType: 'depth', multisampled: true } },
{ texture: { viewDimension: '3d' } }, { storageTexture: { format: 'r32float', viewDimension: '3d' } }, { sampler: {} }, { texture: { multisampled: true, sampleType: 'unfilterable-float' } },
]

let card
const pipelines = new Map()
const shared = []
const covers = (one, other) => one.every((word, i) => i < 2 ? word === other[i] : !(other[i] & ~word))
const textures = new Map()
function borrow(device, settings) {
const key = JSON.stringify(settings), known = textures.get(key)
if (known) return known.users++, known
const texture = Object.assign(device.createTexture(settings), { key, users: 1 })
textures.set(key, texture)
return texture
}
function letGo(texture) {
if (!texture || --texture.users > 0) return
if (textures.get(texture.key) === texture) textures.delete(texture.key)
hint(4 * texture.width * texture.height * texture.depthOrArrayLayers * texture.sampleCount)
texture.destroy()
}
const MUCH = 2 ** 27, isLate = !globalThis.navigator?.userAgentData
let deleted = 0, isCollecting = false
function hint(bytes, least = MUCH) {
deleted += bytes
if (deleted < least || isCollecting || !isLate) return
deleted = 0
collect()
}
async function collect() {
isCollecting = true
let old = {}
const first = new WeakRef({}), last = new WeakRef(old)
try {
for (let n = 0; n < 24 && last.deref(); n++) {
new ArrayBuffer(2 ** 30)
await new Promise(done => setTimeout(done, 50))
if (!first.deref()) old = undefined
}
} catch {}
isCollecting = false
}
function device(fail = console.error) {
return card ??= (async () => {
const adapter = await navigator.gpu?.requestAdapter()
if (!adapter) throw new Error('This browser cannot draw with WebGPU.')
const { maxStorageBufferBindingSize, maxBufferSize } = adapter.limits
const requiredFeatures = adapter.features.has('float32-filterable') ? ['float32-filterable'] : []
const device = await adapter.requestDevice({ requiredFeatures, requiredLimits: { maxStorageBufferBindingSize, maxBufferSize } })
device.onuncapturederror = e => fail(e.error.message)
device.lost.then(() => { device.isLost = true; card = undefined; pipelines.clear(); textures.clear(); shared.length = 0 })
return device
})()
}

class Host {
constructor(device, canvas, ready, fail) {
Object.assign(this, { device, canvas, ready, fail, arrays: new Map(), buffers: new Map(), textures: new Map(), pipelines: new Map(), groups: new Map(), turn: 0, newest: new Map() })
this.context = canvas.getContext('webgpu')
this.format = navigator.gpu.getPreferredCanvasFormat()
this.configure()
}

configure(alphaMode = 'opaque') { this.context.configure({ device: this.device, format: this.format, alphaMode }) }

clear() {
this.configure('premultiplied')
const encoder = this.device.createCommandEncoder()
encoder.beginRenderPass({ colorAttachments: [{ view: this.context.getCurrentTexture().createView(), loadOp: 'clear', storeOp: 'store' }] }).end()
this.device.queue.submit([encoder.finish()])
}

run(words, isHidden = () => false) {
const floats = new Float32Array(words.buffer, words.byteOffset, words.length)
const each = f => { for (let at = 0; at < words.length; at += words[at + 1] + 2) f(OPERATIONS[words[at]], at + 2, at + 2 + words[at + 1]) }
each((operation, from, to) => PIPELINES.has(operation) && operation.call(this, words.subarray(from, to)))
const used = new Set()
each((operation, from) => USES.has(operation) && used.add(this.pipelines.get(words[from])))
const hides = isHidden([...used])
this.hide(hides)
this.list = this.pass = this.computing = null
each((operation, from, to) => PIPELINES.has(operation) || operation.call(this, words.subarray(from, to), floats.subarray(from, to)))
return hides
}

hide(hides) {
const { width, height } = this.canvas
if (hides && this.hidden?.width === width && this.hidden.height === height) return
letGo(this.hidden)
this.hidden = hides ? borrow(this.device, { size: [width, height], format: this.format, usage: GPUTextureUsage.RENDER_ATTACHMENT }) : undefined
}

async read(id, count) {
const copy = this.device.createBuffer({ size: 4 * count, usage: U.MAP_READ | U.COPY_DST }), encoder = this.device.createCommandEncoder()
encoder.copyBufferToBuffer(this.buffer(id), 0, copy, 0, 4 * count)
this.device.queue.submit([encoder.finish()])
await copy.mapAsync(GPUMapMode.READ)
const words = new Uint32Array(copy.getMappedRange().slice(0))
copy.destroy()
return words
}

layout(words, at) {
const entries = Array.from({ length: words[at] }, (_, binding) => ({ binding, visibility: words[at + 2 + 2 * binding], ...READS[words[at + 1 + 2 * binding]] }))
return this.device.createBindGroupLayout({ entries })
}

compile(id, words, bindings, code, make, coverage = [0, 0], needed = coverage) {
const text = (from, to) => new TextDecoder().decode(new Uint8Array(words.buffer, words.byteOffset + from, to - from).slice())
const shader = text(4 * code + 4, 4 * code + 4 + words[code]), key = words.subarray(1, code).join() + shader
const drawsSeveral = coverage[0] || coverage[1]
let pipeline = pipelines.get(key) ?? (drawsSeveral && shared.find(other => covers(other.coverage, needed))?.pipeline)
if (!pipeline) {
const layout = this.layout(words, bindings)
pipeline = { layout, made: null }
pipelines.set(key, pipeline)
if (drawsSeveral) shared.push({ coverage, pipeline })
pipeline.compiled = (async () => {
const module = this.device.createShaderModule({ code: shader })
const { messages } = await module.getCompilationInfo(), faults = messages.filter(({ type }) => type === 'error')
if (faults.length) throw new Error(faults.map(({ lineNum, message }) => `Line ${lineNum} of a shader: ${message}`).join('\n'))
pipeline.made = await make(this.device.createPipelineLayout({ bindGroupLayouts: [layout] }), module)
})().catch(error => { pipeline.failed = true; this.fail(error.message) })
}
this.pipelines.set(id, pipeline)
if (!pipeline.made) pipeline.compiled.then(this.ready)
}
isCompiling(pipelines = [...this.pipelines.values()]) { return pipelines.some(({ made, failed }) => !made && !failed) }
compiled() { return Promise.all([...this.pipelines.values()].map(pipeline => pipeline.compiled)) }

close() {
this.hide(false)
for (const copies of this.buffers.values()) copies.forEach(buffer => buffer.destroy())
for (const { texture } of this.textures.values()) letGo(texture)
}

buffer(id) { const copies = this.buffers.get(id); return copies[this.turn % copies.length] }
written(id) { if (this.buffers.get(id).length > 1) this.newest.set(id, this.turn); return this.buffer(id) }
group(id) { const { copies } = this.groups.get(id); return copies[this.turn % copies.length] }
forgetReaders(id, bytes = 0) {
hint(bytes)
for (const group of this.groups.values()) if (group.reads.has(id)) group.copies = undefined
}
takeTurn() {
for (const [id, turn] of this.newest) {
if (turn === this.turn) continue
const from = this.buffers.get(id)[turn]
this.copies ??= this.device.createCommandEncoder()
this.copies.copyBufferToBuffer(from, 0, this.buffer(id), 0, from.size)
this.newest.delete(id)
}
if (this.copies) this.device.queue.submit([this.copies.finish()])
this.copies = undefined
this.turn = 1 - this.turn
}

get encoder() { return this.list ??= this.device.createCommandEncoder() }
view(id) { return id ? this.textures.get(id).view : (this.hidden ?? this.context.getCurrentTexture()).createView() }
end() { this.pass?.end(); this.computing?.end(); this.pass = this.computing = null }
}

function DROP_BUFFER([id]) { this.forgetReaders(id, this.buffers.get(id)?.reduce((bytes, { size }) => bytes + size, 0)); this.buffers.get(id)?.forEach(buffer => buffer.destroy()); this.buffers.delete(id); this.newest.delete(id) }
function DROP_TEXTURE([id]) {
const { texture } = this.textures.get(id) ?? {}
this.forgetReaders(id)
letGo(texture)
this.textures.delete(id)
}

const OPERATIONS = [
null,
function BUFFER([id, size, usage]) {
DROP_BUFFER.call(this, [id])
const changes = usage & (U.UNIFORM | TAKES_TURNS), make = () => this.device.createBuffer({ size: Math.ceil(size / 4) * 4, usage: usage & 0xffff | U.COPY_DST | (changes ? U.COPY_SRC : 0) })
this.buffers.set(id, changes ? [make(), make()] : [make()])
},
function WRITE(words) {
this.device.queue.writeBuffer(this.written(words[0]), words[1], words.subarray(3, 3 + Math.ceil(words[2] / 4)))
},
function FILL([id, array, count]) {
const bytes = this.arrays.get(array), whole = count & ~3, buffer = this.written(id)
this.device.queue.writeBuffer(buffer, 0, bytes, 0, whole)
if (whole < count) { const rest = new Uint8Array(4); rest.set(bytes.subarray(whole, count)); this.device.queue.writeBuffer(buffer, whole, rest) }
},
function CLEAR([id]) { this.end(); this.encoder.clearBuffer(this.buffer(id)) },
function COPY([from, offset, to, size]) { this.end(); this.encoder.copyBufferToBuffer(this.buffer(from), offset, this.buffer(to), 0, size) },
DROP_BUFFER,
function TEXTURE([id, width, height, depth, format, sampleCount, usage, mipLevelCount]) {
DROP_TEXTURE.call(this, [id])
const settings = { size: [width, height, depth || 1], dimension: depth ? '3d' : '2d', format: FORMATS[format] ?? this.format, sampleCount, usage: usage & 0xffff, mipLevelCount }
const texture = usage & (ONE_FRAME | ONE_PASS) ? borrow(this.device, settings) : this.device.createTexture(settings)
this.textures.set(id, { texture, isLost: !!(usage & ONE_PASS), view: texture.createView(), levels: Array.from({ length: mipLevelCount }, (_, baseMipLevel) => texture.createView({ baseMipLevel, mipLevelCount: 1 })) })
},
DROP_TEXTURE,
function RENDER_PIPELINE(words) {
const [topology, count, format, test, depthWriteEnabled, hasRuns, targets] = words.subarray(11)
const colors = Array.from({ length: targets }, (_, i) => ({ format: FORMATS[words[18 + 2 * i]] ?? this.format, blend: BLENDS[words[19 + 2 * i]] }))
const at = 18 + 2 * targets
this.compile(words[0], words, at, at + 1 + 2 * words[at], (layout, module) => this.device.createRenderPipelineAsync({
layout, multisample: { count }, primitive: { topology: topology ? 'triangle-strip' : 'triangle-list' },
depthStencil: format ? { format: FORMATS[format], depthCompare: ['always', 'less', 'less-equal', 'always', 'always', 'less-equal', 'always', 'less-equal'][test], depthWriteEnabled: !!depthWriteEnabled, stencilFront: COUNTERS[test], stencilBack: test > 5 ? { compare: 'less' } : COUNTERS[test] } : undefined,
vertex: { module, entryPoint: 'vs', buffers: hasRuns ? [{ arrayStride: 0, stepMode: 'instance', attributes: [{ format: 'uint32', offset: 0, shaderLocation: 0 }] }] : [] }, fragment: { module, entryPoint: 'fs', targets: colors },
}), [...words.subarray(1, 7)], [...words.subarray(1, 3), ...words.subarray(7, 11)])
},
function COMPUTE_PIPELINE(words) {
this.compile(words[0], words, 1, 2 + 2 * words[1], (layout, module) => this.device.createComputePipelineAsync({ layout, compute: { module, entryPoint: 'main' } }))
},
function GROUP(words) {
const reads = new Set()
let hasCopies = false
const entries = turn => Array.from({ length: words[2] }, (_, binding) => {
const [kind, id, level] = words.subarray(3 + 3 * binding)
if (kind !== 2) reads.add(id)
const copies = kind ? [] : this.buffers.get(id)
hasCopies ||= copies.length > 1
return { binding, resource: kind === 2 ? this.mixer ??= this.device.createSampler({ magFilter: 'linear', minFilter: 'linear' }) : kind ? this.textures.get(id).levels[level] : { buffer: copies[turn % copies.length] } }
})
const make = turn => this.device.createBindGroup({ layout: this.pipelines.get(words[1]).layout, entries: entries(turn) }), first = make(0)
this.groups.set(words[0], { reads, copies: hasCopies ? [first, make(1)] : [first] })
},
function DROP_GROUP([id]) { this.groups.delete(id) },
function COMPUTE() { this.end(); this.computing = this.encoder.beginComputePass() },
function DISPATCH([pipeline, group, x, y, z]) {
const { made } = this.pipelines.get(pipeline)
if (!made) return
this.computing.setPipeline(made); this.computing.setBindGroup(0, this.group(group)); this.computing.dispatchWorkgroups(x, y, z)
},
function DISPATCH_INDIRECT([pipeline, group, counts]) {
const { made } = this.pipelines.get(pipeline)
if (!made) return
this.computing.setPipeline(made); this.computing.setBindGroup(0, this.group(group)); this.computing.dispatchWorkgroupsIndirect(this.buffer(counts), 0)
},
function RENDER([depth, clears, , isShown, count], floats) {
this.end()
const words = new Uint32Array(floats.buffer, floats.byteOffset, floats.length), NONE = 0xffffffff
const colorAttachments = Array.from({ length: count }, (_, i) => {
const at = 5 + 6 * i, [texture, cleared] = words.subarray(at)
return { view: this.view(texture), clearValue: [...floats.subarray(at + 2, at + 6)], loadOp: cleared ? 'clear' : 'load', ...isShown ? { storeOp: 'discard', resolveTarget: this.view(0) } : { storeOp: 'store' } }
})
const format = this.textures.get(depth)?.texture.format
const depthStencilAttachment = depth === NONE ? undefined : format === 'depth24plus-stencil8' ? { view: this.view(depth), depthClearValue: 1, depthLoadOp: 'clear', depthStoreOp: 'discard', stencilClearValue: floats[2], stencilLoadOp: 'clear', stencilStoreOp: 'discard' } : format === 'stencil8' ? { view: this.view(depth), stencilClearValue: floats[2], stencilLoadOp: clears ? 'clear' : 'load', stencilStoreOp: 'store' } : { view: this.view(depth), depthClearValue: floats[2], depthLoadOp: clears ? 'clear' : 'load', depthStoreOp: this.textures.get(depth).isLost ? 'discard' : 'store' }
this.pass = this.encoder.beginRenderPass({ colorAttachments, depthStencilAttachment })
},
function VIEWPORT(words, floats) {
this.pass.setViewport(floats[0], floats[1], floats[2], floats[3], 0, 1)
this.pass.setScissorRect(words[4], words[5], words[6], words[7])
},
function START_RUN([buffer, offset]) { this.pass.setVertexBuffer(0, this.buffer(buffer), offset) },
function DRAW([pipeline, group, corners, pieces, first]) { if (this.use(pipeline, group)) this.pass.draw(corners, pieces, 0, first) },
function DRAW_INDEXED([pipeline, group, indices, corners, pieces]) {
if (!this.use(pipeline, group)) return
this.pass.setIndexBuffer(this.buffer(indices), 'uint32'); this.pass.drawIndexed(corners, pieces)
},
function DRAW_INDIRECT([pipeline, group, counts, offset]) { if (this.use(pipeline, group)) this.pass.drawIndirect(this.buffer(counts), offset) },
function DRAW_INDEXED_INDIRECT([pipeline, group, indices, counts, offset]) {
if (!this.use(pipeline, group)) return
this.pass.setIndexBuffer(this.buffer(indices), 'uint32'); this.pass.drawIndexedIndirect(this.buffer(counts), offset)
},
function FINISH() { this.end(); this.takeTurn(); this.device.queue.submit([this.encoder.finish()]) },
]
const PIPELINES = new Set(OPERATIONS.filter(operation => operation?.name.endsWith('PIPELINE')))
const USES = new Set(OPERATIONS.filter(operation => operation?.name.startsWith('DRAW') || operation?.name.startsWith('DISPATCH')))

Host.prototype.use = function (pipeline, group) {
const { made } = this.pipelines.get(pipeline)
if (made) { this.pass.setPipeline(made); this.pass.setBindGroup(0, this.group(group)) }
return !!made
}


const LIMITS_FOUND = 5
const numberOf = order => new Float32Array(Uint32Array.of(order >>> 31 ? order & 0x7fffffff : ~order).buffer)[0]

const PAUSE = 3000

let program
let opened = 0
function load(source = new URL('./core.wasm', import.meta.url)) {
return (program ??= (async () => WebAssembly.compile(source instanceof URL || typeof source === 'string' ? await (await fetch(source)).arrayBuffer() : source))())
}

function unpackFigure(file) {
const numbers = new DataView(file.buffer, file.byteOffset, file.length), arrays = new Map()
let at = 4 + numbers.getUint32(0, true)
const messages = file.subarray(0, at)
while (at < file.length) {
const start = at + 8, end = start + numbers.getUint32(at + 4, true)
arrays.set(numbers.getUint32(at, true), file.subarray(start, end))
at = end
}
return { messages, arrays }
}

async function openFigure(canvas, { fail = console.error, parts = 0xffffffff } = {}) {
const [module, card] = await Promise.all([program ?? load(), device(fail)])
const core = (await WebAssembly.instantiate(module, { env: Math })).exports
let id, host, ask, waits, frame = 0
let used = []
let unfinished = 0, size, late
let shown, moves = false
let time, before
let pause, isNear = true
const start = () => {
const own = id = core.viewer_open(Math.min(card.limits.maxStorageBufferBindingSize, card.limits.maxBufferSize, 2 ** 32 - 1), card.features.has('float32-filterable'), !opened++, parts)
ask = before = late = shown = undefined, waits = moves = false, used = [], time = 0
host = new Host(card, canvas, () => {
if (own !== id) return
core.viewer_ready(id)
if (ask && !(waits && host.isCompiling(used))) frame ||= requestAnimationFrame(() => { frame = 0; show(before) })
}, fail)
}
const stop = () => { cancelAnimationFrame(frame); frame = 0; late = undefined; host.close(); core.viewer_close(id); id = undefined; clearTimeout(pause) }
const run = (answer, isHidden) => { startPause(); return execute(answer, isHidden) }
const execute = (answer, isHidden = () => false) => {
const [start, , count, , next] = new Uint32Array(core.memory.buffer, answer >>> 0, 6).slice()
return { next, wasHidden: host.run(new Uint32Array(core.memory.buffer, start, count), pipelines => isHidden(next, pipelines)) }
}
const startPause = () => { clearTimeout(pause); pause = setTimeout(rest, PAUSE) }
const rest = () => {
if (card.isLost) return
execute(core.viewer_drop_frame(id, !isNear))
if (!isNear && canvas.isConnected) shrink()
hint(0, 2 ** 24)
}
let full
const shrink = () => {
if (full) return
const { width, height, offsetWidth, offsetHeight } = canvas
canvas.width = canvas.height = 1
if (canvas.offsetWidth !== offsetWidth || canvas.offsetHeight !== offsetHeight) Object.assign(canvas, { width, height })
else { full = { width, height }; host.clear() }
size = shown = undefined
}
const unshrink = () => { if (full && canvas.width === 1 && canvas.height === 1) Object.assign(canvas, full); full = undefined }
const observer = new IntersectionObserver(entries => {
isNear = entries.at(-1).isIntersecting
if (!isNear) startPause()
else if (ask && !size) show(before)
else unshrink()
}, { rootMargin: '50%' })
const show = (now = performance.now() / 1000) => {
if (card.isLost) return false
unshrink()
if (!canvas.width || !canvas.height) return false
if (!size) host.configure()
late = unfinished > 1 && size === `${canvas.width} ${canvas.height}` ? now : undefined
if (late !== undefined) return moves || shown !== ask.moment
const isCompiling = host.isCompiling(used)
if (!isCompiling) time += Math.max(now - (before ?? now), 0)
before = now
if (waits && isCompiling) return true
const { next, wasHidden } = run(ask.answer(), (next, pipelines) => { used = pipelines; return host.isCompiling(used) && (ask.isSaved || next > 0) })
waits = wasHidden
if (!wasHidden) {
size = `${canvas.width} ${canvas.height}`
unfinished++
shown = ask.moment, moves = next > 0
card.queue.onSubmittedWorkDone().finally(() => { unfinished--; if (late !== undefined) show(late) })
}
return waits || next > 0
}
const drawNow = (question, now) => {
cancelAnimationFrame(frame)
frame = 0
ask = question
return show(now)
}
const saved = (first, second, moment) => core.viewer_draw(id, time, first, second, moment, canvas.width, canvas.height)
start()
observer.observe(canvas)
return {
read(file, state = 1) {
const { messages, arrays } = unpackFigure(file)
this.take(messages, arrays, state)
},
take(messages, arrays, state = 1) {
const place = core.viewer_reserve_memory(id, messages.length) >>> 0
new Uint8Array(core.memory.buffer, place, messages.length).set(messages)
host.arrays = arrays
run(core.viewer_read(id, messages.length, state))
shown = undefined
host.arrays = undefined
},
draw(px, now) {
return drawNow({ answer: () => core.viewer_draw_now(id, time, canvas.width, canvas.height, px), moment: 'live' }, now)
},
movable: ([x, y]) => core.viewer_movable(id, x, y),
shift: (step, scene, [x, y]) => core.viewer_shift(id, step, scene, x, y),
coastTime: scene => core.viewer_coast_time(id, scene),
zoom: (step, scene, [width, height], at) => core.viewer_zoom(id, step, scene, width, height, ...at),
drawSaved(first, second, moment, now) {
return drawNow({ answer: () => saved(first, second, moment), moment: `${first} ${second} ${moment}`, isSaved: true }, now)
},
async compile(moments) {
unshrink()
for (const moment of moments) run(saved(...moment), () => true)
await host.compiled()
},
async limits(state, plot, left, right) {
const find = () => {
unshrink()
run(core.viewer_limits(id, state, plot, left, right, canvas.width, canvas.height))
return host.read(LIMITS_FOUND, 7)
}
let words = find()
if (host.isCompiling()) { await Promise.all([words, host.compiled()]); words = find() }
const [, , , low, , high] = await words
if (high) return [-numberOf(low), numberOf(high)]
},
share: (state, number, [from, other]) => Boolean(core.viewer_share(id, state, number, from, other)),
async array(state, number) {
const answer = core.viewer_array(id, state, number), [buffer, bytes] = new Uint32Array(core.memory.buffer, answer >>> 0, 6).slice(4)
run(answer)
return (await host.read(buffer, Math.ceil(bytes / 4))).buffer.slice(0, bytes)
},
isLost: () => !!card.isLost,
compiled: () => host.compiled(),
restart() { stop(); start() },
close() { observer.disconnect(); stop() },
}
}


const MOVE = 2, BUTTON = 3, KEY = 4, TEXT = 5, INSIDE = 6, FOCUS = 7, SCROLL = 9, PINCH = 10
const LEFT = 0, RIGHT = 1
const STEP = 40
const HOLD = 500, SECOND_TAP = 350

function listen(canvas, signal, { tell, movable, shift, zoom, coastTime: coastTimeOf }) {
const on = (name, f, target = canvas, capture = false) => target.addEventListener(name, f, { signal, capture, passive: false })
const sharpness = () => canvas.width / canvas.clientWidth
const place = event => {
const box = canvas.getBoundingClientRect(), px = canvas.width / box.width
return [(event.clientX - box.left) * px, (event.clientY - box.top) * px]
}
const isTouch = event => event.pointerType === 'touch'

const press = (event, isDown) => { tell(MOVE, 0, ...place(event)); tell(BUTTON, [0, 2, 1][event.button] ?? event.button, +isDown) }
on('contextmenu', event => event.preventDefault())
on('wheel', event => {
tell(MOVE, 0, ...place(event))
const pixels = event.deltaMode === 1 ? 20 : event.deltaMode === 2 ? canvas.clientHeight : 1
const isPinch = event.ctrlKey && !held.has(KEYS.ControlLeft) && !held.has(KEYS.ControlRight)
const follows = isPinch ? tell(PINCH, 0, Math.exp(-event.deltaY / 100) - 1) : tell(SCROLL, 0, (-event.deltaX * pixels) / STEP, (-event.deltaY * pixels) / STEP)
if (follows) event.preventDefault()
})

let inside = false
const enter = now => { inside = now; tell(INSIDE, +now) }
on('pointerenter', () => enter(true))
on('pointerleave', event => isTouch(event) || enter(false))
on('pointerdown', event => { if (inside && isTouch(event) && event.target !== canvas) enter(false) }, window, true)

const fingers = new Map()
let down, started, scene, stretches, timer, tapped = 0
let speed = 0, moved = 0, coastTime = 0, coasts = false, stopped = false
const slowDown = (time, now = performance.now()) => { speed *= Math.exp((moved - now) / 1000 / time); moved = now }
const middle = () => {
const [a, b = a] = fingers.values(), apart = [0, 1].map(i => Math.abs(a[i] - b[i]))
return { at: [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2], apart: apart.map(length => Math.max(length, 20 * sharpness())), far: Math.max(Math.hypot(...apart), 1) }
}
const hold = button => {
if (down === button) return
if (down !== undefined) tell(BUTTON, down, 0)
if (button !== undefined) { tell(MOVE, 0, ...middle().at); tell(BUTTON, button, 1) }
down = button
}
const touch = event => {
if (fingers.size === 2) return
clearTimeout(timer)
fingers.set(event.pointerId, place(event))
if (fingers.size === 1) {
stopped = coasts
coasts = false
speed = 0
started = place(event)
scene = movable(started)
coastTime = scene ? coastTimeOf(scene) : 0
if (scene) timer = setTimeout(() => { started = undefined; hold(LEFT) }, HOLD)
return
}
started = undefined
const { apart: [x, y] } = middle()
stretches = [x >= 0.58 * y, y >= 0.58 * x]
hold(scene ? undefined : RIGHT)
}
const drag = event => {
if (!fingers.has(event.pointerId)) return touch(event)
const before = middle(), at = place(event)
if (started) {
const [right, down] = [at[0] - started[0], at[1] - started[1]]
if (Math.hypot(right, down) < 6 * sharpness()) return
clearTimeout(timer)
if (coastTime && Math.abs(right) > Math.abs(down)) { scene = undefined; coastTime = 0 }
started = undefined
if (!scene) hold(LEFT)
else return void fingers.set(event.pointerId, at)
}
fingers.set(event.pointerId, at)
const now = middle(), by = [0, 1].map(i => now.at[i] - before.at[i]), step = before.far / now.far
tell(MOVE, 0, ...now.at)
if (!scene || down !== undefined) return fingers.size === 2 && tell(PINCH, 0, 1 / step - 1)
shift(scene, by)
slowDown(0.04)
speed += by[1] / 0.04
if (fingers.size === 2) zoom(scene, stretches[0] === stretches[1] ? [step, step] : [0, 1].map(i => stretches[i] ? before.apart[i] / now.apart[i] : 1), now.at)
}
const lift = event => {
if (!fingers.has(event.pointerId)) return
clearTimeout(timer)
if (started && event.type === 'pointerup' && !stopped) {
const isSecond = event.timeStamp - tapped < SECOND_TAP
if (isSecond) tell(KEY, KEYS.ControlLeft, 1)
hold(LEFT)
hold()
if (isSecond) tell(KEY, KEYS.ControlLeft, 0)
tapped = isSecond ? 0 : event.timeStamp
}
if (!started && coastTime && down === undefined && fingers.size === 1) {
slowDown(0.04)
coasts = Math.abs(speed) > 50 * sharpness()
}
started = undefined
hold()
fingers.delete(event.pointerId)
}
on('pointerdown', event => {
canvas.setPointerCapture(event.pointerId)
canvas.focus({ preventScroll: true })
isTouch(event) ? touch(event) : press(event, true)
})
on('pointermove', event => isTouch(event) ? drag(event) : tell(MOVE, 0, ...place(event)))
for (const name of ['pointerup', 'pointercancel']) on(name, event => isTouch(event) ? lift(event) : press(event, false))

canvas.tabIndex = 0
canvas.style.outline = 'none'
const held = new Set()
const release = () => { for (const key of held) tell(KEY, key, 0); held.clear() }
const pressKey = event => {
const key = KEYS[event.code]
if (key) { held.add(key); return tell(KEY, key, event.repeat ? 2 : 1) }
}
on('keydown', event => {
const follows = pressKey(event)
const shortcut = (event.ctrlKey || event.metaKey) && !event.getModifierState('AltGraph')
if (event.key.length === 1 && !shortcut) tell(TEXT, event.key.codePointAt(0))
if (follows && !shortcut && event.key !== 'Tab' && !/^F\d+$/.test(event.key)) event.preventDefault()
})
on('keydown', event => { if (inside && !event.target?.closest?.('canvas, input, textarea, select, [contenteditable]')) pressKey(event) }, window)
on('keyup', event => {
const key = KEYS[event.code]
if (!key || !held.delete(key)) return
tell(KEY, key, 0)
if (key === KEYS.MetaLeft || key === KEYS.MetaRight) release()
}, window, true)
on('focus', () => tell(FOCUS, 1))
on('blur', () => { release(); tell(FOCUS, 0) })
on('blur', release, window)
signal.addEventListener('abort', () => clearTimeout(timer))
return {
coast(now) {
if (!coasts) return false
const before = speed
slowDown(coastTime, now)
shift(scene, [0, (before - speed) * coastTime])
return coasts = Math.abs(speed) > 10 * sharpness()
},
cancel() {
clearTimeout(timer)
hold()
fingers.clear()
coasts = false
},
}
}

const KEYS = {
Space: 32, Quote: 39, Comma: 44, Minus: 45, Period: 46, Slash: 47, Semicolon: 59, Equal: 61, BracketLeft: 91, Backslash: 92, BracketRight: 93, Backquote: 96,
Escape: 256, Enter: 257, Tab: 258, Backspace: 259, Insert: 260, Delete: 261, ArrowRight: 262, ArrowLeft: 263, ArrowDown: 264, ArrowUp: 265, PageUp: 266, PageDown: 267,
Home: 268, End: 269, CapsLock: 280, ScrollLock: 281, NumLock: 282, PrintScreen: 283, Pause: 284, NumpadDecimal: 330, NumpadDivide: 331, NumpadMultiply: 332,
NumpadSubtract: 333, NumpadAdd: 334, NumpadEnter: 335, NumpadEqual: 336, ShiftLeft: 340, ControlLeft: 341, AltLeft: 342, MetaLeft: 343, ShiftRight: 344,
ControlRight: 345, AltRight: 346, MetaRight: 347, ContextMenu: 348,
}
for (let i = 0; i < 26; i++) KEYS['Key' + String.fromCharCode(65 + i)] = 65 + i
for (let i = 0; i < 10; i++) { KEYS['Digit' + i] = 48 + i; KEYS['Numpad' + i] = 320 + i }
for (let i = 1; i < 25; i++) KEYS['F' + i] = 289 + i


function controlScenes({ size, scene: whole }, canvas, signal, later) {
const all = scene => [scene, ...scene.children.flatMap(all)]
const scenes = all(whole).filter(({ limits, eyeposition }) => limits || eyeposition), starts = new Map(scenes.map(scene => [scene, scene.limits]))
const sharpness = () => Math.min(canvas.width / size[0], canvas.height / size[1])
const inFigure = ([x, y]) => [(x - canvas.width / 2) / sharpness() + size[0] / 2, (canvas.height / 2 - y) / sharpness() + size[1] / 2]
const sceneAt = ([x, y]) => scenes.findLast(({ area }) => x >= area[0] && x <= area[0] + area[2] && y >= area[1] && y <= area[1] + area[3])

const down = new Set()
const isOn = setting => {
if (!Array.isArray(setting)) return setting === true || down.has(setting)
const [how, ...parts] = setting
if (how === 'not') return !isOn(parts[0])
return how === 'or' ? parts.some(isOn) : parts.every(isOn) && (how === 'and' || down.size === parts.length)
}
const axes = ({ controls }) => ['x', 'y', 'z'].map(axis => isOn(controls[`fix_${axis}_key`]))

let mouse = [0, 0], scene, action, corner, clicked = 0
const showAll = () => { scene.limits ? scene.change({ limits: starts.get(scene) }) : scene.center(); later() }
const shift = (scene, right, up) => {
const { unit, controls: { mouse_translationspeed: speed = 1 } } = scene
scene.translate(-right * speed * unit[0], -up * speed * unit[1], 0, axes(scene))
later()
}
const zoom = step => {
const scene = sceneAt(mouse), { scroll_mod, zoombutton, cad, zoom_shift_lookat } = scene?.controls ?? {}
if (!isOn(scroll_mod ?? zoombutton)) return false
scene.zoom(step(scene), scene.limits || cad || zoom_shift_lookat ? mouse : undefined)
later()
return true
}

const rectangle = () => scene.children.at(-1).plots[0]
const around = (left, low, right, high) => [left, low, right, low, right, high, left, high]
const sides = () => [0, 1].map(i => [corner, mouse].map(at => Math.min(Math.max(at[i] - scene.area[i], 0), scene.area[2 + i])).sort((a, b) => a - b))
function select() {
const [[left, right], [low, high]] = sides(), [, , width, height] = scene.area
rectangle().change({ visible: true, positions: new Float32Array([...around(0, 0, width, height), ...around(left, low, right, high)]) })
later()
}
function choose() {
const { limits, unit } = scene, chosen = sides()
if (chosen.every(([low, high]) => high - low > 4)) scene.change({ limits: chosen.flatMap((side, i) => side.map(at => limits[2 * i] + at * unit[i])) })
rectangle().change({ visible: false })
later()
}

let flies = 0
function fly() {
if (!scene?.eyeposition) return void (flies = 0)
const { controls, eyeposition, lookat, unit, area } = scene, now = performance.now(), seconds = (now - flies) / 1000
const between = (more, less) => (isOn(controls[more + '_key']) - isOn(controls[less + '_key'])) * seconds
const move = [between('right', 'left'), between('up', 'down'), between('backward', 'forward')]
const turn = [between('tilt_up', 'tilt_down'), between('pan_left', 'pan_right'), between('roll_counterclockwise', 'roll_clockwise')]
const wider = between('zoom_out', 'zoom_in'), opens = between('increase_fov', 'decrease_fov'), step = 1 + controls.keyboard_zoomspeed * seconds, isMoving = list => list.some(by => by)
const shown = controls.keyboard_translationspeed * unit[1] * area[3], far = controls.keyboard_translationspeed * Math.hypot(...eyeposition.map((x, i) => x - lookat[i]))
if (isMoving(move)) scene.translate(shown * move[0], shown * move[1], far * move[2], axes(scene))
if (isMoving(turn)) scene.rotate(...turn.map(by => by * controls.keyboard_rotationspeed), axes(scene))
if (wider) scene.zoom(step ** Math.sign(wider))
if (opens) scene.change({ fov: Math.min(Math.max(scene.fov * step ** Math.sign(opens), 0.1), 179) })
if (isMoving([...move, ...turn, wider, opens])) later()
flies = down.size && now
if (flies) requestAnimationFrame(fly)
}

const does = {
[MOVE](_, x, y) {
const [left, low] = mouse
mouse = inFigure([x, y])
const right = mouse[0] - left, up = mouse[1] - low, under = action ? scene : sceneAt(mouse)
canvas.style.cursor = !under ? '' : under.limits && (!action || action === 'select') ? 'crosshair' : action ? 'grabbing' : 'grab'
if (action === 'select') select()
if (action === 'move') shift(scene, right, up)
if (action === 'turn') {
const angle = 0.008 * scene.controls.mouse_rotationspeed
scene.rotate(angle * up, -angle * right, 0, axes(scene), mouse)
later()
}
},
[BUTTON](button, isDown) {
if (!isDown) {
down.delete(button)
if (action === 'select') choose()
action = undefined
if (!scene || String(corner) !== String(mouse)) return
const now = performance.now()
if (now - clicked < 350) showAll()
clicked = now
return
}
down.add(button)
scene = sceneAt(mouse)
corner = mouse
if (!scene) return
const { rotation_button, translation_button, panbutton, reset: shows } = scene.controls
if (isOn(shows)) showAll()
else action = isOn(translation_button ?? panbutton) ? 'move' : isOn(rotation_button) ? 'turn' : scene.limits && button === LEFT && 'select'
},
[KEY](key, isDown) {
isDown ? down.add(key) : down.delete(key)
if (!isDown || !scene) return false
if (isOn(scene.controls.reset)) showAll()
if (scene.eyeposition && !flies) { flies = performance.now(); requestAnimationFrame(fly) }
return Object.values(scene.controls).flat(9).includes(key)
},
[SCROLL]: (_, x, y) => zoom(({ limits, controls }) => limits ? (1 - controls.zoomspeed) ** (y / 2.5) : (1 + 0.1 * controls.mouse_zoomspeed) ** (-y / 2.5)),
[PINCH]: (_, more) => zoom(() => 1 / (1 + more)),
}
if (!scenes.length) return
canvas.style.touchAction = 'none'
listen(canvas, signal, {
tell: (kind, code, x, y) => does[kind]?.(code, x, y),
movable: place => { const scene = sceneAt(inFigure(place)); return scene?.limits && scene },
shift: (scene, [right, down]) => shift(scene, right / sharpness(), -down / sharpness()),
zoom(scene, step, at) { scene.zoom(step, inFigure(at)); later() },
coastTime: () => 0,
})
}


async function open(canvas) {
load(await unpack(CORE))
const camera = MAKIE && cameraOf((await WebAssembly.instantiate(await unpack(MAKIE), { env: Math })).instance.exports), core = await openFigure(canvas, { parts: PART_BITS })
const places = new Map(), ended = new AbortController()
let count = 0
return {
async load(source) {
const { files, messages, arrays, parts, ...figure } = await readPage(source), state = ++count
needs(parts)
const isThere = ([number, address]) => places.get(address)?.some(place => core.share(state, number, place))
const missing = files.filter(file => !isThere(file))
const loaded = await Promise.all(missing.map(([, address, width]) => read(address, width)))
missing.forEach((file, i) => isThere(file) || arrays.set(file[0], loaded[i]))
for (const [number, address] of files) places.set(address, [...places.get(address) ?? [], [state, number]])
core.take(messages, arrays, state)
return new Figure(figure, state, core, camera)
},
draw(first, second = first, moment = 0, time) {
if (first !== second) needs(['moments'])
return core.drawSaved(first.state, second.state, moment, time)
},
compile(...figures) {
if (figures.length > 1) needs(['moments'])
return core.compile(figures.flatMap(({ state }, i) => i ? [[figures[i - 1].state, state, 0.5], [state, state, 0]] : [[state, state, 0]]))
},
control(figure, later) {
if (MAKIE) controlScenes(figure, canvas, ended.signal, later)
},
close() { ended.abort(); core.close() },
}
}

class Figure {
constructor({ size, scene, content, free_array }, state, core, camera) {
const viewer = { core, state, camera, freeArray: free_array }, scenes = []
Object.assign(this, { state, size, scene: new Scene(scene, viewer, scenes) })
this.content = content.map(block => new Block(block, scenes))
}
}

class Block {
constructor({ type, scene, blockscene }, scenes) {
this.type = type
this.scene = scenes[scene]
this.blockscene = scenes[blockscene]
}
}

class Scene {
#viewer
#camera
#known
constructor({ camera, plots, children, ...values }, viewer, scenes) {
this.#viewer = viewer
this.#camera = camera
this.#known = ['limits', 'eyeposition', 'lookat', 'upvector', 'fov', 'near', 'far'].filter(name => name in values)
scenes.push(this)
Object.assign(this, values, { plots: plots.map(plot => new Plot(plot, viewer)), children: children.map(child => new Scene(child, viewer, scenes)) })
}
change(values) {
if (!this.#camera) fail(NOT_MOVABLE)
check('This scene', values, this.#known)
Object.assign(this, values)
const { number, settings } = this.#camera, { numbers } = this.#makie(settings)
const matrices = { projection: [...numbers.subarray(18, 34)], projectionview: [...numbers.subarray(34)] }
this.#viewer.core.take(messages([{ op: 'put_scene', number, ...matrices }]), new Map(), this.#viewer.state)
}

rotate(x, y, z = 0, axes = NO_AXES, at) {
if (this.limits) fail('A flat scene does not turn.')
const { has_fixed_axis, is_around_lookat, circles } = this.#camera ?? {}, [left, bottom] = this.area, [mouseX, mouseY] = at ?? [left, bottom]
this.#move('rotate', x, y, z, mouseX - left, mouseY - bottom, has_fixed_axis, is_around_lookat, ...at ? circles : NO_AXES, ...axes)
}
translate(x, y, z = 0, axes = NO_AXES) {
this.limits ? this.#move('translate_flat', x, y) : this.#move('translate', x, y, z, ...axes)
}
zoom(step, at) {
const [left, bottom, width, height] = this.area, [x, y] = at ?? [left + width / 2, bottom + height / 2]
if (this.limits) return this.#move('zoom_flat', ...Array.isArray(step) ? step : [step, step], x - left, y - bottom)
if (Array.isArray(step)) fail('A 3D scene zooms by one number.')
this.#move('zoom', step, x - left, y - bottom, this.#camera?.is_perspective, !!at && this.controls?.cad)
}
center() {
if (this.limits) fail('A flat scene has no center.')
this.#move(this.#camera?.settings.replace('camera', 'center'), ...this.#camera?.box ?? [])
}
get unit() {
const [, , width, height] = this.area, { limits } = this
if (limits) return [(limits[1] - limits[0]) / width, (limits[3] - limits[2]) / height]
const { result } = this.#makie('unit', this.#camera?.is_perspective)
return [result, result]
}

#move(name, ...given) {
const { numbers } = this.#makie(name, ...given), moved = {}
let at = 0
for (const name of this.#known) moved[name] = this[name].length ? [...numbers.subarray(at, at += this[name].length)] : numbers[at++]
this.#camera.lens = [...numbers.subarray(at, at + this.#camera.lens.length)]
this.change(moved)
}

#makie(name, ...given) {
if (!this.#camera) fail(NOT_MOVABLE)
return this.#viewer.camera(name, [...this.#known.flatMap(name => this[name]), ...this.#camera.lens, this.area[2], this.area[3]], given)
}
}

class Plot {
#viewer
#own
#known
constructor({ type, visible, plots, ...own }, viewer) {
this.#viewer = viewer
this.#own = own
Object.assign(this, { type, visible })
for (const [name, attribute] of Object.entries(own.attributes ?? {})) this.#show(name, attribute.value)
if (own.shader) own.shader.words = Uint32Array.from(own.shader.words)
for (const [name, parameter] of Object.entries(own.shader?.parameters ?? {})) {
const numbers = wordsOf(parameter, own.shader.words).map(([words, at]) => words[at])
this[name] = numbers.length > 1 ? numbers : numbers[0]
}
this.#known = Object.keys(this).filter(name => name !== 'type')
this.plots = plots.map(plot => new Plot(plot, viewer))
}

change(values) {
const number = this.#number(), { attributes, shader } = this.#own, sent = [], arrays = new Map(), changed = {}, plot = {}
check(`This ${this.type}`, values, this.#known)
for (const [name, value] of Object.entries(values)) {
const parameter = shader?.parameters[name], attribute = attributes[name]
if (parameter) {
const given = [value].flat(), places = wordsOf(parameter, shader.words)
if (given.length !== places.length) fail(`"${name}" of this ${this.type} has ${places.length} numbers, and not ${given.length}.`)
places.forEach(([words, at], i) => { words[at] = given[i] })
plot.parameters = shader.words
} else if (name === 'visible') {
plot.visible = value
} else if (attribute?.each) {
for (const [part, numbers] of Object.entries(attribute.each)) changed[part] = numbers.map(number => number * value)
} else if (ArrayBuffer.isView(value)) {
const { array, ...shape } = this.#newArray(name, attribute, value)
sent.push({ op: 'put_array', number: array, ...shape })
arrays.set(array, new Uint8Array(value.buffer, value.byteOffset, value.byteLength))
changed[attribute.name] = { array }
} else if (attribute) {
changed[attribute.name] = value
}
this.#show(name, ArrayBuffer.isView(value) ? undefined : value)
}
if (values.color && isClear(values.color)) plot.opaque = false
if (Object.keys(changed).length) plot.attributes = changed
sent.push({ op: 'change_plot', number, ...plot })
if (plot.parameters && shader.number) sent.push({ op: 'put_parameters', number: shader.number, parameters: shader.words })
this.#viewer.core.take(messages(sent), arrays, this.#viewer.state)
}

async dataLimits(left, right) {
return this.#viewer.core.limits(this.#viewer.state, this.#number(), left, right)
}

#number() {
return this.#own.number ?? fail(`This ${this.type} consists of other plots. Use those, which are in its \`plots\`.`)
}

#show(name, value) {
const { core, state } = this.#viewer, attribute = this.#own.attributes?.[name]
const read = async () => new TYPES[attribute.type](await core.array(state, attribute.array))
Object.defineProperty(this, name, { enumerable: true, configurable: true, ...value === undefined ? { get: read } : { value } })
}

#newArray(name, attribute, value) {
const dtype = Object.keys(TYPES).find(type => value instanceof TYPES[type]), width = attribute.takes[dtype], count = value.length / width
if (!width) fail(`"${name}" of this ${this.type} can't be a ${value.constructor.name}.`)
if (value.length % width) fail(`"${name}" of this ${this.type} has ${width} numbers for each point, so ${value.length} are not a whole number of points.`)
const size = attribute.size?.reduce((a, b) => a * b) === count ? attribute.size : [count]
if (!attribute.array || attribute.is_computed) Object.assign(attribute, { array: this.#viewer.freeArray++, is_computed: false })
Object.assign(attribute, { type: dtype, size })
return { array: attribute.array, width, size, dtype }
}
}

const TYPES = { f32: Float32Array, u8: Uint8Array }
const NO_AXES = [false, false, false]
const NOT_MOVABLE = 'JavaScript can move only a 3D scene, or a flat one with `cam2d!`.'
const fail = message => { throw new Error(message) }
function check(what, values, known) {
for (const name in values) if (!known.includes(name)) fail(`${what} has no "${name}" that can change, but ${known.map(name => `"${name}"`).join(', ')}.`)
}
function needs(parts) {
const missing = parts.filter(part => !PARTS.includes(part))
if (missing.length) fail(`This viewer was saved for other figures and lacks: ${missing.join(', ')}. Save all figures that it draws into its folder.`)
}
const isClear = color => color instanceof Uint8Array ? color.some((value, i) => i % 4 === 3 && value < 255) : Array.isArray(color) && color[3] < 1

const WORDS = { f: Float32Array, i: Int32Array, u: Uint32Array }
const wordsOf = ({ place, types }, { buffer }) => [...types].map((type, i) => [new WORDS[type](buffer), place + i])

function cameraOf(makie) {
const place = makie.memory.grow(1) * 65536
return (name, camera, given) => {
const numbers = new Float64Array(makie.memory.buffer, place, makie.camera_numbers())
numbers.set(camera)
return { result: makie[name](place, ...given), numbers }
}
}


const get = async (url, settings) => { const answer = await fetch(url, settings); return answer.ok ? answer : fail(`${url} could not be loaded: ${answer.status} ${answer.statusText}`) }

async function readPage(source) {
const isPage = source instanceof Document, url = isPage ? source.baseURI : new URL(source, document.baseURI)
const page = isPage ? source : new DOMParser().parseFromString(await (await get(url)).text(), 'text/html')
const structure = page.getElementById('structure'), description = page.getElementById('description')
if (!structure || !description) fail(`${url} is not a figure that WgpuMakie saved.`)
const figure = JSON.parse(structure.textContent), { messages, arrays } = unpackFigure(await unpack(description.textContent))
return { ...figure, messages, arrays, files: Object.entries(figure.files).map(([number, { file, width }]) => [Number(number), new URL(file, url).href, width]) }
}

const read = async (address, width) => joinRows(await inflate((await get(address, { cache: 'force-cache' })).body), width)

const unpack = async text => inflate(new Blob([Uint8Array.from(atob(text.trim()), letter => letter.charCodeAt(0))]).stream())
const inflate = async stream => new Uint8Array(await new Response(stream.pipeThrough(new DecompressionStream('gzip'))).arrayBuffer())
function joinRows(rows, width) {
const bytes = new Uint8Array(rows.length)
for (let row = 0, from = 0; row < width; row++) for (let to = row; to < bytes.length; to += width) bytes[to] = rows[from++]
return bytes
}


function messages(list) {
const bytes = pack({ op: 'batch', messages: list }), file = new Uint8Array(4 + bytes.length)
new DataView(file.buffer).setUint32(0, bytes.length, true)
file.set(bytes, 4)
return file
}
function pack(value) {
if (typeof value === 'boolean') return [value ? 0xc3 : 0xc2]
if (typeof value === 'string') return [0xa0 + value.length, ...new TextEncoder().encode(value)]
if (typeof value === 'number') {
const isWhole = Number.isInteger(value) && value >= 0 && value < 2 ** 32, view = new DataView(new ArrayBuffer(isWhole ? 4 : 8))
isWhole ? view.setUint32(0, value) : view.setFloat64(0, value)
return [isWhole ? 0xce : 0xcb, ...new Uint8Array(view.buffer)]
}
if (Array.isArray(value) || ArrayBuffer.isView(value)) return [0xdc, value.length >> 8, value.length & 255, ...Array.from(value).flatMap(pack)]
const entries = Object.entries(value)
return [0x80 + entries.length, ...entries.flatMap(([key, entry]) => [...pack(key), ...pack(entry)])]
}

const PARTS = ["animation","camera_flat","camera_numbers","dashes","large","lines","moments","order","requests","shapes","smoothing","translate_flat","transparency","triangles","zoom_flat"], PART_BITS = 16327
const CORE = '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'
const MAKIE = 'H4sIAKpgNWsCA+2cTYwMQRTHX3VVzzTFbrPY2VkfVc0Bg4iDj5NZEXF0dDNjDbuYncns+MwksweCEwkSEZIxIiQubtxIXCQu4iAuxFEkEhISBwfvVTXLpBPic1B/sf969Xtd703n7c5ms9tQHC8zAGD7wgJvNptQYPg/3WwYYdRgjYLftIFHnOMS94A1C6Jpruix2c1YQAc14kNMnLIrcwBeyjG066aXE7w0tp/Xi2PAaeWPHKpW6pAyu+Oj8S4frozjalkuzTxgEAifwef/vFhTpvoAIKdN7xG9Psf9VMCabGjihJDpdyKbKpfKldohD3qGi+VSrbhtbF95e6k2DkLGGzv3FuvgD8RRFVm1NFwf3V/aNl4v1keHIVAJbP9o6cC2WgmvxQimJ6Vs3145OJnSO5iQUtxRrBo6IxvTSq0+UtlVK1ZHRoc/NtCnE2BHB7OTcjpa6J+bkDPZw8DAcGmsXqol3YNBlcC+7GBuQkpHA/MGbUryPZiftTTxHizQCbCjA5WU09GCnpuQM9lDlKpVsGAJFk6p14pj43tpvUQcrlTKsFTsGxutQ67nE7Gzs2wKYbteLspFnOAV0xibeuYsywkYWiUfeB6OfWMhDLW8PRFbBIptgDU8Yy1UTMHQKW/3ai+wS4ZLYZYKV3H2DWb9Vux3Yn8c+7PYn8d+jXzC6t36NbwV7z/o2L/XEZ/zbN6p2N918FeMOstBGHnnyTPKu7QRjJ6tb0fepXX8uGdTIOImJVD88xSOKROYgq8uAoUpXOFRns04fvfOx0U+TGGSqClAa7HdYZrc270I5AvGeMPLe3ks5BWnAx4hyHyVIgNqPLC2Eu2z9g/a3a3WQmsZa8raWrzx+T20ik/arCBuH/IKG78UpS+vIzi5K/AlRgHuLp7cvaNSyr8UTcHdLcr01jqvKKoq0zBGdMWIAnoVGNGphWlMYv2JYGiCvZ8KIOVVn6mGgsU0CPGm8nI8ozlZqAUZaJ8s0CmytTpNtlIHZEpPIVusp5Jt1ZJsi55GltfTyTbrHsVyvKB70XAzJAM9g0zpmWQjug8NM2eRBXo2Gp45h6yq+9HwzAxZqAfQsHqWuhYRUJSJBqlQIZrbpnBtNI/CkWh+u0Xx1mgBxdVI2fhgpDFGi9qtdXBQgRpQeGVWUX5GUVa/MqyKbDaxOYbNMqzPMrq1M4jNNCw0rNeyArJBNb2t5qke3F2gpuFHrSSxrVSPWNawjGH9lm2hesTmGDbLsD7LNlM9YjMNCw3rtSxv6k2helNNvcDUSxNbS/WIZQ3LGNZv2UqqR2yOYbMM67NsMdUjNtOw0LBey5QZucE2DuE83BVqAX7kShPLGDZALGtYxrB+YqFhs4nNMWyWYX3EAlPPp3opU0+YepwYyIsMgHWt5H2vm9v7uySPpdzNdHKSV4T7RHD6muS6752Sbn9Xfe/eVX+G/s3huM27uT2nv32+rrv5+mvU7bP01r2RfYv+s6k47b7CdJ26fWYeuZn5F9XtY3fXjd1fL3nS/VzVyemT5BvffUI4/WdyU+/0/0medt/8ODl9IfnSvRU4/TeSD924O/1bcjPt9K9JvnYz7fRfSb6e6UbeycnJycnJyenXSpYB2G+TPN4tv+AjL3RLJ0mST7u5ux+XfPJPvz550/3JmtN3SB6d7gbHycnJyelPSR7phm/P5CbmNRR8fNARa0V8HQBuePHDkVqRsA9TER+fkhQ/eIVTHChGcSD3MobH2Gt8m7v4sr3CvxQJPE7QQ5XaH4+z5Xx7ijKZAWVy7IS3I4aZk50IW5KQKSZgCKQ8zhg9YEhOMDB6tR6+ol+V9wFfFojdik4AAA=='
export { open }
