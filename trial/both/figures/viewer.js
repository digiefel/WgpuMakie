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
const MAKIE = 'H4sIACuvNWsCA+2cTYwMQRTHX3VVzzTFbrPY2VkfVc0Bg4iDj5NZEXF0dDNjDbuYncns+MwksweCEwkSEZIxIiQubtxIXCQu4iAuxFEkEhISBwfvVTXLpBPic1B/sf969Xtd703n7c5ms9tQHC8zAGD7wgJvNptQYPg/3WwYYdRgjYLftIFHnOMS94A1C6Jpruix2c1YQAc14kNMnLIrcwBeyjG066aXE7w0tp/Xi2PAaeWPHKpW6pAyu+Oj8S4frozjalkuzTxgEAifwef/vFhTpvoAIKdN7xG9Psf9VMCabGjihJDpdyKbKpfKldohD3qGi+VSrbhtbF95e6k2DkLGGzv3FuvgD8RRFVm1NFwf3V/aNl4v1keHIVAJbP9o6cC2WgmvxQimJ6Vs3145OJnSO5iQUtxRrBo6IxvTSq0+UtlVK1ZHRoc/NtCnE2BHB7OTcjpa6J+bkDPZw8DAcGmsXqol3YNBlcC+7GBuQkpHA/MGbUryPZiftTTxHizQCbCjA5WU09GCnpuQM9lDlKpVsGAJFk6p14pj43tpvUQcrlTKsFTsGxutQ67nE7Gzs2wKYbteLspFnOAV0xibeuYsywkYWiUfeB6OfWMhDLW8PRFbBIptgDU8Yy1UTMHQKW/3ai+wS4ZLYZYKV3H2DWb9Vux3Yn8c+7PYn8d+jXzC6t36NbwV7z/o2L/XEZ/zbN6p2N918FeMOstBGHnnyTPKu7QRjJ6tb0fepXX8uGdTIOImJVD88xSOKROYgq8uAoUpXOFRns04fvfOx0U+TGGSqClAa7HdYZrc270I5AvGeMPLe3ks5BWnAx4hyHyVIgNqPLC2Eu2z9g/a3a3WQmsZa8raWrzx+T20ik/arCBuH/IKG78UpS+vIzi5K/AlRgHuLp7cvaNSyr8UTcHdLcr01jqvKKoq0zBGdMWIAnoVGNGphWlMYv2JYGiCvZ8KIOVVn6mGgsU0CPGm8nI8ozlZqAUZaJ8s0CmytTpNtlIHZEpPIVusp5Jt1ZJsi55GltfTyTbrHsVyvKB70XAzJAM9g0zpmWQjug8NM2eRBXo2Gp45h6yq+9HwzAxZqAfQsHqWuhYRUJSJBqlQIZrbpnBtNI/CkWh+u0Xx1mgBxdVI2fhgpDFGi9qtdXBQgRpQeGVWUX5GUVa/MqyKbDaxOYbNMqzPMrq1M4jNNCw0rNeyArJBNb2t5qke3F2gpuFHrSSxrVSPWNawjGH9lm2hesTmGDbLsD7LNlM9YjMNCw3rtSxv6k2helNNvcDUSxNbS/WIZQ3LGNZv2UqqR2yOYbMM67NsMdUjNtOw0LBey5QZucE2DuE83BVqAX7kShPLGDZALGtYxrB+YqFhs4nNMWyWYX3EAlPPp3opU0+YepwYyIsMgHWt5H2vm9v7uySPpdzNdHKSV4T7RHD6muS6752Sbn9Xfe/eVX+G/s3huM27uT2nv32+rrv5+mvU7bP01r2RfYv+s6k47b7CdJ26fWYeuZn5F9XtY3fXjd1fL3nS/VzVyemT5BvffUI4/WdyU+/0/0medt/8ODl9IfnSvRU4/TeSD924O/1bcjPt9K9JvnYz7fRfSb6e6UbeycnJycnJyenXSpYB2G+TPN4tv+AjL3RLJ0mST7u5ux+XfPJPvz550/3JmtN3SB6d7gbHycnJyelPSR7phm/P5CbmNRR8fNARa0V8HQBuePHDkVqRsA9TER+fkhQ/eIVTHChGcSD3MobH2Gt8m7v4sr3CvxQJPE7QQ5XaH4+z5Xx7ijKZAWVy7IS3I4aZk50IW5KQKSZgCKQ8zhg9YEhOMDB6tR6+ol+V9wFfFojdik4AAA=='
export { open }
