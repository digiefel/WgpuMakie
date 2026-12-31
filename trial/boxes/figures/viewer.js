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
const MAKIE = 'H4sIAKCxNWsCA+2cTYwMQRTHX3VVzzTFbrPY2VkfVc0Bg4iDj5NZEXF0dDNjDbuYncns+MwksweCEwkSEZIxIiQubtxIXCQu4iAuxFEkEhISBwfvVTXLpBPic1B/sf969Xtd703n7c5ms9tQHC8zAGD7wgJvNptQYPg/3WwYYdRgjYLftIFHnOMS94A1C6Jpruix2c1YQAc14kNMnLIrcwBeyjG066aXE7w0tp/Xi2PAaeWPHKpW6pAyu+Oj8S4frozjalkuzTxgEAifwef/vFhTpvoAIKdN7xG9Psf9VMCabGjihJDpdyKbKpfKldohD3qGi+VSrbhtbF95e6k2DkLGGzv3FuvgD8RRFVm1NFwf3V/aNl4v1keHIVAJbP9o6cC2WgmvxQimJ6Vs3145OJnSO5iQUtxRrBo6IxvTSq0+UtlVK1ZHRoc/NtCnE2BHB7OTcjpa6J+bkDPZw8DAcGmsXqol3YNBlcC+7GBuQkpHA/MGbUryPZiftTTxHizQCbCjA5WU09GCnpuQM9lDlKpVsGAJFk6p14pj43tpvUQcrlTKsFTsGxutQ67nE7Gzs2wKYbteLspFnOAV0xibeuYsywkYWiUfeB6OfWMhDLW8PRFbBIptgDU8Yy1UTMHQKW/3ai+wS4ZLYZYKV3H2DWb9Vux3Yn8c+7PYn8d+jXzC6t36NbwV7z/o2L/XEZ/zbN6p2N918FeMOstBGHnnyTPKu7QRjJ6tb0fepXX8uGdTIOImJVD88xSOKROYgq8uAoUpXOFRns04fvfOx0U+TGGSqClAa7HdYZrc270I5AvGeMPLe3ks5BWnAx4hyHyVIgNqPLC2Eu2z9g/a3a3WQmsZa8raWrzx+T20ik/arCBuH/IKG78UpS+vIzi5K/AlRgHuLp7cvaNSyr8UTcHdLcr01jqvKKoq0zBGdMWIAnoVGNGphWlMYv2JYGiCvZ8KIOVVn6mGgsU0CPGm8nI8ozlZqAUZaJ8s0CmytTpNtlIHZEpPIVusp5Jt1ZJsi55GltfTyTbrHsVyvKB70XAzJAM9g0zpmWQjug8NM2eRBXo2Gp45h6yq+9HwzAxZqAfQsHqWuhYRUJSJBqlQIZrbpnBtNI/CkWh+u0Xx1mgBxdVI2fhgpDFGi9qtdXBQgRpQeGVWUX5GUVa/MqyKbDaxOYbNMqzPMrq1M4jNNCw0rNeyArJBNb2t5qke3F2gpuFHrSSxrVSPWNawjGH9lm2hesTmGDbLsD7LNlM9YjMNCw3rtSxv6k2helNNvcDUSxNbS/WIZQ3LGNZv2UqqR2yOYbMM67NsMdUjNtOw0LBey5QZucE2DuE83BVqAX7kShPLGDZALGtYxrB+YqFhs4nNMWyWYX3EAlPPp3opU0+YepwYyIsMgHWt5H2vm9v7uySPpdzNdHKSV4T7RHD6muS6752Sbn9Xfe/eVX+G/s3huM27uT2nv32+rrv5+mvU7bP01r2RfYv+s6k47b7CdJ26fWYeuZn5F9XtY3fXjd1fL3nS/VzVyemT5BvffUI4/WdyU+/0/0medt/8ODl9IfnSvRU4/TeSD924O/1bcjPt9K9JvnYz7fRfSb6e6UbeycnJycnJyenXSpYB2G+TPN4tv+AjL3RLJ0mST7u5ux+XfPJPvz550/3JmtN3SB6d7gbHycnJyelPSR7phm/P5CbmNRR8fNARa0V8HQBuePHDkVqRsA9TER+fkhQ/eIVTHChGcSD3MobH2Gt8m7v4sr3CvxQJPE7QQ5XaH4+z5Xx7ijKZAWVy7IS3I4aZk50IW5KQKSZgCKQ8zhg9YEhOMDB6tR6+ol+V9wFfFojdik4AAA=='
export { open }
