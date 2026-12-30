// {"figures":["random-walk/line-desktop.html","random-walk/line-phone.html"],"parts":["animation","camera_flat","camera_numbers","dashes","large","lines","moments","order","requests","shapes","smoothing","translate_flat","transparency","triangles","zoom_flat"]}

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
const MAKIE = 'H4sIAIwhNWsCA+2cTYwMQRTHX3VVzzTFbrPY2VkfVc0Bg4iDj5NZEXF0dDNjDbuYncns+MwksweCEwkSEZIxIiQubtxIXCQu4iAuxFEkEhISBwfvVTXLpBPic1B/sf969Xtd703n7c5ms9tQHC8zAGD7wgJvNptQYPg/3WwYYdRgjYLftIFHnOMS94A1C6Jpruix2c1YQAc14kNMnLIrcwBeyjG066aXE7w0tp/Xi2PAaeWPHKpW6pAyu+Oj8S4frozjalkuzTxgEAifwef/vFhTpvoAIKdN7xG9Psf9VMCabGjihJDpdyKbKpfKldohD3qGi+VSrbhtbF95e6k2DkLGGzv3FuvgD8RRFVm1NFwf3V/aNl4v1keHIVAJbP9o6cC2WgmvxQimJ6Vs3145OJnSO5iQUtxRrBo6IxvTSq0+UtlVK1ZHRoc/NtCnE2BHB7OTcjpa6J+bkDPZw8DAcGmsXqol3YNBlcC+7GBuQkpHA/MGbUryPZiftTTxHizQCbCjA5WU09GCnpuQM9lDlKpVsGAJFk6p14pj43tpvUQcrlTKsFTsGxutQ67nE7Gzs2wKYbteLspFnOAV0xibeuYsywkYWiUfeB6OfWMhDLW8PRFbBIptgDU8Yy1UTMHQKW/3ai+wS4ZLYZYKV3H2DWb9Vux3Yn8c+7PYn8d+jXzC6t36NbwV7z/o2L/XEZ/zbN6p2N918FeMOstBGHnnyTPKu7QRjJ6tb0fepXX8uGdTIOImJVD88xSOKROYgq8uAoUpXOFRns04fvfOx0U+TGGSqClAa7HdYZrc270I5AvGeMPLe3ks5BWnAx4hyHyVIgNqPLC2Eu2z9g/a3a3WQmsZa8raWrzx+T20ik/arCBuH/IKG78UpS+vIzi5K/AlRgHuLp7cvaNSyr8UTcHdLcr01jqvKKoq0zBGdMWIAnoVGNGphWlMYv2JYGiCvZ8KIOVVn6mGgsU0CPGm8nI8ozlZqAUZaJ8s0CmytTpNtlIHZEpPIVusp5Jt1ZJsi55GltfTyTbrHsVyvKB70XAzJAM9g0zpmWQjug8NM2eRBXo2Gp45h6yq+9HwzAxZqAfQsHqWuhYRUJSJBqlQIZrbpnBtNI/CkWh+u0Xx1mgBxdVI2fhgpDFGi9qtdXBQgRpQeGVWUX5GUVa/MqyKbDaxOYbNMqzPMrq1M4jNNCw0rNeyArJBNb2t5qke3F2gpuFHrSSxrVSPWNawjGH9lm2hesTmGDbLsD7LNlM9YjMNCw3rtSxv6k2helNNvcDUSxNbS/WIZQ3LGNZv2UqqR2yOYbMM67NsMdUjNtOw0LBey5QZucE2DuE83BVqAX7kShPLGDZALGtYxrB+YqFhs4nNMWyWYX3EAlPPp3opU0+YepwYyIsMgHWt5H2vm9v7uySPpdzNdHKSV4T7RHD6muS6752Sbn9Xfe/eVX+G/s3huM27uT2nv32+rrv5+mvU7bP01r2RfYv+s6k47b7CdJ26fWYeuZn5F9XtY3fXjd1fL3nS/VzVyemT5BvffUI4/WdyU+/0/0medt/8ODl9IfnSvRU4/TeSD924O/1bcjPt9K9JvnYz7fRfSb6e6UbeycnJycnJyenXSpYB2G+TPN4tv+AjL3RLJ0mST7u5ux+XfPJPvz550/3JmtN3SB6d7gbHycnJyelPSR7phm/P5CbmNRR8fNARa0V8HQBuePHDkVqRsA9TER+fkhQ/eIVTHChGcSD3MobH2Gt8m7v4sr3CvxQJPE7QQ5XaH4+z5Xx7ijKZAWVy7IS3I4aZk50IW5KQKSZgCKQ8zhg9YEhOMDB6tR6+ol+V9wFfFojdik4AAA=='
export { open }
