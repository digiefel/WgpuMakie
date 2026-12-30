// {"figures":["../line-desktop.html","../line-phone.html"],"parts":["animation","camera_flat","camera_numbers","dashes","large","lines","moments","order","requests","shapes","smoothing","translate_flat","transparency","triangles","zoom_flat"]}

const U = GPUBufferUsage, FORMATS = [null, 'rgba8unorm', 'depth32float', 'r32float', 'r32uint', 'rg32uint', 'rgba16float', 'stencil8', 'depth24plus-stencil8', 'r8unorm']
const over = { srcFactor: 'one', dstFactor: 'one-minus-src-alpha' }, sum = { srcFactor: 'one', dstFactor: 'one' }, under = { srcFactor: 'one-minus-dst-alpha', dstFactor: 'one' }, keep = { srcFactor: 'zero', dstFactor: 'one' }, empty = { srcFactor: 'zero', dstFactor: 'zero' }, through = { srcFactor: 'zero', dstFactor: 'one-minus-src' }
const TAKES_TURNS = 0x10000, ONE_FRAME = 0x10000, ONE_PASS = 0x20000
const LOSES_CARD = /AppleWebKit(?!.*(Chrome|Version\/(?!27\.[12]\b)))/
const WITHOUT_MEMORY = LOSES_CARD.test(globalThis.navigator?.userAgent) ? 0 : GPUTextureUsage.TRANSIENT_ATTACHMENT ?? 0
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
const settings = { size: [width, height, depth || 1], dimension: depth ? '3d' : '2d', format: FORMATS[format] ?? this.format, sampleCount, usage: usage & 0xffff | (usage & ONE_PASS ? WITHOUT_MEMORY : 0), mipLevelCount }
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
const MAKIE = 'H4sIAE8gNWsCA+2cTYwMQRTHX3VVzzTFbrPY2VkfVc0Bg4iDj5NZEXF0dDNjDbuYncns+MwksweCEwkSEZIxIiQubtxIXCQu4iAuxFEkEhISBwfvVTXLpBPic1B/sf969Xtd703n7c5ms9tQHC8zAGD7wgJvNptQYPg/3WwYYdRgjYLftIFHnOMS94A1C6Jpruix2c1YQAc14kNMnLIrcwBeyjG066aXE7w0tp/Xi2PAaeWPHKpW6pAyu+Oj8S4frozjalkuzTxgEAifwef/vFhTpvoAIKdN7xG9Psf9VMCabGjihJDpdyKbKpfKldohD3qGi+VSrbhtbF95e6k2DkLGGzv3FuvgD8RRFVm1NFwf3V/aNl4v1keHIVAJbP9o6cC2WgmvxQimJ6Vs3145OJnSO5iQUtxRrBo6IxvTSq0+UtlVK1ZHRoc/NtCnE2BHB7OTcjpa6J+bkDPZw8DAcGmsXqol3YNBlcC+7GBuQkpHA/MGbUryPZiftTTxHizQCbCjA5WU09GCnpuQM9lDlKpVsGAJFk6p14pj43tpvUQcrlTKsFTsGxutQ67nE7Gzs2wKYbteLspFnOAV0xibeuYsywkYWiUfeB6OfWMhDLW8PRFbBIptgDU8Yy1UTMHQKW/3ai+wS4ZLYZYKV3H2DWb9Vux3Yn8c+7PYn8d+jXzC6t36NbwV7z/o2L/XEZ/zbN6p2N918FeMOstBGHnnyTPKu7QRjJ6tb0fepXX8uGdTIOImJVD88xSOKROYgq8uAoUpXOFRns04fvfOx0U+TGGSqClAa7HdYZrc270I5AvGeMPLe3ks5BWnAx4hyHyVIgNqPLC2Eu2z9g/a3a3WQmsZa8raWrzx+T20ik/arCBuH/IKG78UpS+vIzi5K/AlRgHuLp7cvaNSyr8UTcHdLcr01jqvKKoq0zBGdMWIAnoVGNGphWlMYv2JYGiCvZ8KIOVVn6mGgsU0CPGm8nI8ozlZqAUZaJ8s0CmytTpNtlIHZEpPIVusp5Jt1ZJsi55GltfTyTbrHsVyvKB70XAzJAM9g0zpmWQjug8NM2eRBXo2Gp45h6yq+9HwzAxZqAfQsHqWuhYRUJSJBqlQIZrbpnBtNI/CkWh+u0Xx1mgBxdVI2fhgpDFGi9qtdXBQgRpQeGVWUX5GUVa/MqyKbDaxOYbNMqzPMrq1M4jNNCw0rNeyArJBNb2t5qke3F2gpuFHrSSxrVSPWNawjGH9lm2hesTmGDbLsD7LNlM9YjMNCw3rtSxv6k2helNNvcDUSxNbS/WIZQ3LGNZv2UqqR2yOYbMM67NsMdUjNtOw0LBey5QZucE2DuE83BVqAX7kShPLGDZALGtYxrB+YqFhs4nNMWyWYX3EAlPPp3opU0+YepwYyIsMgHWt5H2vm9v7uySPpdzNdHKSV4T7RHD6muS6752Sbn9Xfe/eVX+G/s3huM27uT2nv32+rrv5+mvU7bP01r2RfYv+s6k47b7CdJ26fWYeuZn5F9XtY3fXjd1fL3nS/VzVyemT5BvffUI4/WdyU+/0/0medt/8ODl9IfnSvRU4/TeSD924O/1bcjPt9K9JvnYz7fRfSb6e6UbeycnJycnJyenXSpYB2G+TPN4tv+AjL3RLJ0mST7u5ux+XfPJPvz550/3JmtN3SB6d7gbHycnJyelPSR7phm/P5CbmNRR8fNARa0V8HQBuePHDkVqRsA9TER+fkhQ/eIVTHChGcSD3MobH2Gt8m7v4sr3CvxQJPE7QQ5XaH4+z5Xx7ijKZAWVy7IS3I4aZk50IW5KQKSZgCKQ8zhg9YEhOMDB6tR6+ol+V9wFfFojdik4AAA=='
export { open }
