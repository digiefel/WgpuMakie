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
const CORE = 'H4sIAGGxNWsCA6RbBXAsRRAd2d2T3Us2aOAje4vl4+52hzsfKaSgcAqCOxQhCR48ePCgCfIhePDgwYMHDx7cITivpzvHHQQr8uu2ZWZ6enpmuntn9qvt9ttDK6X0cd4q25q2NkUP3batBmbbiNZEekCZAwpVWhU9dCs9HaMNOErB14y2AiWGNAYFQK2Z2wqyVepQAx+AK0kbAHRIlQ5TVApEIBUHbVI/cBynmjyp2LYSIFVaoBsLYFamraWt7bBxPVrQA0vOtFYLoh5AEU0ID97nChBBHMEqZUDRj4VwUcpJbeM/McVhJPwwAOoUo+byVtJGDAAkK22q5JPejLFJZJowuMC1EruRxKxIRI2QkUozHhc0gCKsMBu+0gN0d5axV5jLTJxThdAYHZicUrNGJooiG9pMnTFGzear2bP1Wqkko+gvG+VmUKpIWEY1ZFXBzwJHY88ojyp46RxqzhmJh59W2tBfoPN6Ls+fW2XmmaZJWdVofeXrQGuV85TxjLG+yWQLGR1P9jwVq3nz8+XmVyiGHgso1TiNDZSvFlwIvSq7cG6RRRsWW9xfQk27pFJLqXyQt0vnvfqZlA2WUfWeP3PdstMq0iaceTpvOa1zOZvVfh3oSZnlvRVW9L1ZMipTmGUaZVeaqW56q7L+dGo6X6kZp1+5wQb13vTWt5OmnSGAhlDcC0pl7VsN8Vkss1L31bkwc6uOgj122mOvfQ8xKjxw150O2mnfbfbae6c9lYqE2mH3vfbbSfnTC7nvTvvttO+BO23DjVQmrPC32xFWraIOUeUGIXfcd6+9t9l53+322EmtGlZ42x2k1o+E2m7ffbc7RHWbcXq/Xbbbdyd1sSkIvfuue+y6/37qEuPtsd2ue6pLTYQh/fBRcJm5NtJe2xyq9LneLQ3mVGblkl5ZpV6pbfWCSrxSvH/qreYwVRrSP4XAyiM61qlfhs3jxC+pJVU28RMPk5A45sLMbGJmwswNmbkmM1dm5t7M3IWZ2zLVoZls11ypU2Ajg6UZbM7gYAZdmtv2SttuadMnsF/4A0IPChx27ZZVQzoJSklzZYwBCs10DKLEA7AjOvHQhRkGTPwlzZBm/qjmal7ioQfzOVX7WjdD3izNpef0T3mluMGgRcmQpU7mRB/cut1jOGYZdnncSycgsDG9b5pZ0nRIrW6B/VKrj2qhvFf4AwKHpXxIygeFPyL8z4U/Kvx2X7QY793n8g7hdwnsFn6vL/0Lv1/ggC/9+dK/8IcFjvjSry96jPcrsD2QfgPRQ2BvIP0L7BLYL7BP6g0KPSRwOJB+hB4VOCawPYPyGdBPRsaTYX6vwG6BXRme3IGA4YjADmrXn6EpXRxTCqI9C2I5raQfaf+5wI4sqnRmmwlX0kUW8Iz29vYhg36ovFfKgfZVpLlFitLELmkeJ2hKao1l1SOEaocOEqqmYhKyYhwS1rakuYlp8xzRrzrhhiR+XqPHaFb0ybEpugj25rgKs/pzMstUNFgpSoLJBiJ/IvFH5ZqJzHIPJzIVM3UGUU2mcUmj2HpjWYZ90uWwyB8herSm6zEpas+D7shXF3XlRXEq6q0p6peiASoarCkaznPfQznZtgI7hd83Xp4nXaSpqJcXnfLS1OkUVldpD0W3UKQS3VtTpTsUHUPpkOjBmioDoegaii5Ej4Y1uoSiSyi6EN0R1egSiQ4R6SBFQLtranVFgBqLhmrp5XQfwWG9b+LHJgkQHJrnRM36UIVXGh20JaqE1eOVB1Siy/qwVB9yGJB4k0mp7inZ/ZtT26RUaryVE5sYoBQbTH1Y1ok+pkxtVtqcqqZBoppURI9sanZbx1u5pIqGJLUUNfrwmtMMWhetWZn/2ZUTU8QmSM1qBZ0YV5YAgTapP1mpTQuKLIHtNimx6DTSYbkdPhb9EtwMnZZ//dW2lOOOHkQ5gyhHchDlWCIE7Zv6CQwBOSZRorqiKs2Ic4Qxw28CMOBF6EOFbghFA4hmgatqwuW0aU3UZBpbWbcULeFxYqbALCqxZS+2qO/k9JTM/s2JZtF2KZUNb9RGt9o21yTFGDdGI9RtLGs2uy3rY4iPf3bjSYlprZ2GajMjWHvcD+mCqrEnYstqIxarUt9JLzWVEGtMYp04ewhN5m6JJZHNaSDWCBIfgIbqscKwWxtygZCUNm221WCWygcfmQYkJFNWmxUoomYPK6uNgSlMoIYxgqKP6cRkTqbsDcIwiTS3ACj1UT/1oSBmNESXGYjU4CCOBxtPSv3NoDjQw8iwfuJMePA+qSUJOgGwLBtZ47JOtmbZmmXr32WHdVAJgbY5xmKMg3Av7cHqqabF59ECM0ZMZFfzaPnRooJwmypefrIkdALjeBgdrOd0FoYuASiALIWJQUovSDUS6FG9eQy9PkGFEaxhrP2pmBYdWzBGs820FpRb5+FzGopBFceHyVBzC+jj2okicY6UmRrnMVRFrj71nTFSXlilYdeDZeI5EIEQNJFDbilhC0I7ILuVvLUKlpYCDMGVgjh0yz7lnZfaddw4kTNhaBpmBtrp3LZDO3LNtMz6Aibbc9CDDNkbOHvAl+DfxtpQ8hnvluo5FYtKDSatpPfB4MiEBu4BIiEHNoyaaRhhcxzRwEPuK6RgiO5RHsNNhScbCKV6brI1KTGiN3UDU5y7Gs5dDeeuJmH/5HJXZjYxM2Hmhsxck5krM3NvZu7CzG2Z6tBMtmuu1CmwkcHSDDZncDCDLs1te6Vtt7TpE9gv/AGhBwUOA0ruinmKDY8TnsLNCgYOB1OglXPjnDbbmm+zLTB0n9ktrYOldVyHXz02AjnX2n8oiGGiLx7oOO3cq9ovO7JtI6+23JTvOP+m4cuGnn30HJQR/cpx57579NSj3p19SsED+ebILV+f8tSb57+pphTgM9N8E7RMyf9Aa+xYVr58+gfPfdQ9OnJaV9uUQi5Bjy90nHb5vSc/eSPoEPTjx7/72I33vfzi2lMKAchTrrv0zLt6Xj15oymFPMh3jnj1gZvvHPw1N6Xgg+w655ipP3x4xMfzTilo0vCiS3uPefPi0QWnFCzIT0589diuJ6+9frkpBQPyinPPeeaDe4c/GoAPiMgQiVOxNKiaQTWI5WBdWD2CLqiB3zSpgTNDAwD6bTqpaGhRoShk92TYqURRmOSxHHU8bRQyqoDmHZrYeLooxzKV63W0ptdinosSgtNHWa5JREM8Q5QJWdUiqw1m0SeMAgBPXGnsVzPZwvJq5rLBEhlut+OkBdl/eIX0QHYdUSF9kGO/kwG1PbJCwo+X+o8iEhFsUggX4yfRZLUw+SzEPnqo3aa2bFrIJFGpqblI8dPf2O06GnZE8ceLZ4wNSG4n46V6U7B9HRdNaPkaauRLhVSNOwQOYB5mGDLIVAVyOX5z3AjYJ7DTNMczES1wSODnhsu7LdMDlulRwJkBOzym+z2mh5lOoMLmSypA2oSbVw2lqERJV6LIEwJ2WvZXw4Zhv8AuQzohqDQQpZg5oLnRICCttlUBRuCw68nB17uKMIUtm03TENGHR1sMEYGImYSTilkaIRzdNONl1AvgtEm+9AQiaVy2bpGaP+/zv9j3p/5w+eBF3z75Tbvs7ZsfG3v6oSce+fhXxTvr/tcfeKX36we/6JFdOnTyO29d0XPJadeC9kB/dk7HJ6fe/+zR14E24i+OufXEr3pvvfr1VVnkxUN3dN54/Xd378U7+bveCy579sdHu/adUohpr356+9Tun5+77hCW//wNR9345iNHXXcYnASR39144/FPffxy05RCAWTn6IlnfH3vp9c8rNhJ/PzAp2/fNPJq36OKd/oZ13z5/TsPTX33edANoK+68Zlrjrj02tNektF892z3Sb3XHvnVR6CzoC+56IbrL3pycPgL0PWg776847U3j3rrpO9BR6BvvOeIB++857RPjm/bqACb0waEe4+mDR0eI6xE04TCh+uOGkCYtpIW43a+1z94ze0f3L4g7amSLZEf+em1G4486YWjLritbcokkL9+Ndx17XN3HHG/2ojqmJCWRxRXhMIj1YdJTHsiS3tiGrAngQVQH9VVl+SxyLq+PaL9c3doo+JZUGVWVHE1YVtyH7ORr2pwSFjpIiFXhS2HBUlub2Y8Zi9O557To850tyyt1gScHnBdcmWKilZV8rf9sqopyk7AnRxlJuDOGwUTcOeP/Am4C0feBNwFIjsBd77IhLXDTwuTFU1CO/7iLd1KTDqKubJyO2RakLqF3RLnbCH2vImTsjmGUtmj3E4nEajYGM8CV7SiqxSUzR/LllDReJn9c7t4vMxr+VO76ajMJDnOexGmOeboP8YcqObWVFysjTzazS7cA8ZCqWiSZUl/MEUttYgqu2GOD9K/aWml/qnJKjVN4KMnw0ffSA1VaeXd/qn10ty63llgXqXQziUw1r2RlNv5b+wevFj0erIYhxBxOOOJgur42VQdPtP8eLQoGzJA2WxcwOwlFqjebBLiVp5cfTECHAYsACIUFOvZSVY5wnPOe/bUS988+eXFSaU8K8A9prBnVSqDFtWOgqrXOh5d7fM2QkKS//OG8ULm1m4NW7UGTM0aYC398qPXHvvuZw88+cbjagqp6aIIRI3bO49lKns/8f+4WExI2/vPK8yXLQGr9hRD2RckatDSexf8opvzkKIesUfg9+llpPDHgk4piGoKEPAnXqueYwf8Pl2T5KSG0oMNU+8PyUaQRJS0FfMQ6nGOD6/nQnScxtwoMZwSo05ljVBofcfwrCIIO/pjw7DLMmy3LvbqTVO1mjNtjHAK0I5wC8NikbtIDGzMNBcbqGqieIFJzX5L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'
const MAKIE = 'H4sIAGGxNWsCA+2cTYwMQRTHX3VVzzTFbrPY2VkfVc0Bg4iDj5NZEXF0dDNjDbuYncns+MwksweCEwkSEZIxIiQubtxIXCQu4iAuxFEkEhISBwfvVTXLpBPic1B/sf969Xtd703n7c5ms9tQHC8zAGD7wgJvNptQYPg/3WwYYdRgjYLftIFHnOMS94A1C6Jpruix2c1YQAc14kNMnLIrcwBeyjG066aXE7w0tp/Xi2PAaeWPHKpW6pAyu+Oj8S4frozjalkuzTxgEAifwef/vFhTpvoAIKdN7xG9Psf9VMCabGjihJDpdyKbKpfKldohD3qGi+VSrbhtbF95e6k2DkLGGzv3FuvgD8RRFVm1NFwf3V/aNl4v1keHIVAJbP9o6cC2WgmvxQimJ6Vs3145OJnSO5iQUtxRrBo6IxvTSq0+UtlVK1ZHRoc/NtCnE2BHB7OTcjpa6J+bkDPZw8DAcGmsXqol3YNBlcC+7GBuQkpHA/MGbUryPZiftTTxHizQCbCjA5WU09GCnpuQM9lDlKpVsGAJFk6p14pj43tpvUQcrlTKsFTsGxutQ67nE7Gzs2wKYbteLspFnOAV0xibeuYsywkYWiUfeB6OfWMhDLW8PRFbBIptgDU8Yy1UTMHQKW/3ai+wS4ZLYZYKV3H2DWb9Vux3Yn8c+7PYn8d+jXzC6t36NbwV7z/o2L/XEZ/zbN6p2N918FeMOstBGHnnyTPKu7QRjJ6tb0fepXX8uGdTIOImJVD88xSOKROYgq8uAoUpXOFRns04fvfOx0U+TGGSqClAa7HdYZrc270I5AvGeMPLe3ks5BWnAx4hyHyVIgNqPLC2Eu2z9g/a3a3WQmsZa8raWrzx+T20ik/arCBuH/IKG78UpS+vIzi5K/AlRgHuLp7cvaNSyr8UTcHdLcr01jqvKKoq0zBGdMWIAnoVGNGphWlMYv2JYGiCvZ8KIOVVn6mGgsU0CPGm8nI8ozlZqAUZaJ8s0CmytTpNtlIHZEpPIVusp5Jt1ZJsi55GltfTyTbrHsVyvKB70XAzJAM9g0zpmWQjug8NM2eRBXo2Gp45h6yq+9HwzAxZqAfQsHqWuhYRUJSJBqlQIZrbpnBtNI/CkWh+u0Xx1mgBxdVI2fhgpDFGi9qtdXBQgRpQeGVWUX5GUVa/MqyKbDaxOYbNMqzPMrq1M4jNNCw0rNeyArJBNb2t5qke3F2gpuFHrSSxrVSPWNawjGH9lm2hesTmGDbLsD7LNlM9YjMNCw3rtSxv6k2helNNvcDUSxNbS/WIZQ3LGNZv2UqqR2yOYbMM67NsMdUjNtOw0LBey5QZucE2DuE83BVqAX7kShPLGDZALGtYxrB+YqFhs4nNMWyWYX3EAlPPp3opU0+YepwYyIsMgHWt5H2vm9v7uySPpdzNdHKSV4T7RHD6muS6752Sbn9Xfe/eVX+G/s3huM27uT2nv32+rrv5+mvU7bP01r2RfYv+s6k47b7CdJ26fWYeuZn5F9XtY3fXjd1fL3nS/VzVyemT5BvffUI4/WdyU+/0/0medt/8ODl9IfnSvRU4/TeSD924O/1bcjPt9K9JvnYz7fRfSb6e6UbeycnJycnJyenXSpYB2G+TPN4tv+AjL3RLJ0mST7u5ux+XfPJPvz550/3JmtN3SB6d7gbHycnJyelPSR7phm/P5CbmNRR8fNARa0V8HQBuePHDkVqRsA9TER+fkhQ/eIVTHChGcSD3MobH2Gt8m7v4sr3CvxQJPE7QQ5XaH4+z5Xx7ijKZAWVy7IS3I4aZk50IW5KQKSZgCKQ8zhg9YEhOMDB6tR6+ol+V9wFfFojdik4AAA=='
export { open }
