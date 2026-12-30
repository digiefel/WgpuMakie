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
const MAKIE = 'H4sIAGxbNWsCA+2cTYwMQRTHX3VVzzTFbrPY2VkfVc0Bg4iDj5NZEXF0dDNjDbuYncns+MwksweCEwkSEZIxIiQubtxIXCQu4iAuxFEkEhISBwfvVTXLpBPic1B/sf969Xtd703n7c5ms9tQHC8zAGD7wgJvNptQYPg/3WwYYdRgjYLftIFHnOMS94A1C6Jpruix2c1YQAc14kNMnLIrcwBeyjG066aXE7w0tp/Xi2PAaeWPHKpW6pAyu+Oj8S4frozjalkuzTxgEAifwef/vFhTpvoAIKdN7xG9Psf9VMCabGjihJDpdyKbKpfKldohD3qGi+VSrbhtbF95e6k2DkLGGzv3FuvgD8RRFVm1NFwf3V/aNl4v1keHIVAJbP9o6cC2WgmvxQimJ6Vs3145OJnSO5iQUtxRrBo6IxvTSq0+UtlVK1ZHRoc/NtCnE2BHB7OTcjpa6J+bkDPZw8DAcGmsXqol3YNBlcC+7GBuQkpHA/MGbUryPZiftTTxHizQCbCjA5WU09GCnpuQM9lDlKpVsGAJFk6p14pj43tpvUQcrlTKsFTsGxutQ67nE7Gzs2wKYbteLspFnOAV0xibeuYsywkYWiUfeB6OfWMhDLW8PRFbBIptgDU8Yy1UTMHQKW/3ai+wS4ZLYZYKV3H2DWb9Vux3Yn8c+7PYn8d+jXzC6t36NbwV7z/o2L/XEZ/zbN6p2N918FeMOstBGHnnyTPKu7QRjJ6tb0fepXX8uGdTIOImJVD88xSOKROYgq8uAoUpXOFRns04fvfOx0U+TGGSqClAa7HdYZrc270I5AvGeMPLe3ks5BWnAx4hyHyVIgNqPLC2Eu2z9g/a3a3WQmsZa8raWrzx+T20ik/arCBuH/IKG78UpS+vIzi5K/AlRgHuLp7cvaNSyr8UTcHdLcr01jqvKKoq0zBGdMWIAnoVGNGphWlMYv2JYGiCvZ8KIOVVn6mGgsU0CPGm8nI8ozlZqAUZaJ8s0CmytTpNtlIHZEpPIVusp5Jt1ZJsi55GltfTyTbrHsVyvKB70XAzJAM9g0zpmWQjug8NM2eRBXo2Gp45h6yq+9HwzAxZqAfQsHqWuhYRUJSJBqlQIZrbpnBtNI/CkWh+u0Xx1mgBxdVI2fhgpDFGi9qtdXBQgRpQeGVWUX5GUVa/MqyKbDaxOYbNMqzPMrq1M4jNNCw0rNeyArJBNb2t5qke3F2gpuFHrSSxrVSPWNawjGH9lm2hesTmGDbLsD7LNlM9YjMNCw3rtSxv6k2helNNvcDUSxNbS/WIZQ3LGNZv2UqqR2yOYbMM67NsMdUjNtOw0LBey5QZucE2DuE83BVqAX7kShPLGDZALGtYxrB+YqFhs4nNMWyWYX3EAlPPp3opU0+YepwYyIsMgHWt5H2vm9v7uySPpdzNdHKSV4T7RHD6muS6752Sbn9Xfe/eVX+G/s3huM27uT2nv32+rrv5+mvU7bP01r2RfYv+s6k47b7CdJ26fWYeuZn5F9XtY3fXjd1fL3nS/VzVyemT5BvffUI4/WdyU+/0/0medt/8ODl9IfnSvRU4/TeSD924O/1bcjPt9K9JvnYz7fRfSb6e6UbeycnJycnJyenXSpYB2G+TPN4tv+AjL3RLJ0mST7u5ux+XfPJPvz550/3JmtN3SB6d7gbHycnJyelPSR7phm/P5CbmNRR8fNARa0V8HQBuePHDkVqRsA9TER+fkhQ/eIVTHChGcSD3MobH2Gt8m7v4sr3CvxQJPE7QQ5XaH4+z5Xx7ijKZAWVy7IS3I4aZk50IW5KQKSZgCKQ8zhg9YEhOMDB6tR6+ol+V9wFfFojdik4AAA=='
export { open }
