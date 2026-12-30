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
const MAKIE = 'H4sIAAMeNWsCA+2cTYwMQRTHX3VVzzTFbrPY2VkfVc0Bg4iDj5NZEXF0dDNjDbuYncns+MwksweCEwkSEZIxIiQubtxIXCQu4iAuxFEkEhISBwfvVTXLpBPic1B/sf969Xtd703n7c5ms9tQHC8zAGD7wgJvNptQYPg/3WwYYdRgjYLftIFHnOMS94A1C6Jpruix2c1YQAc14kNMnLIrcwBeyjG066aXE7w0tp/Xi2PAaeWPHKpW6pAyu+Oj8S4frozjalkuzTxgEAifwef/vFhTpvoAIKdN7xG9Psf9VMCabGjihJDpdyKbKpfKldohD3qGi+VSrbhtbF95e6k2DkLGGzv3FuvgD8RRFVm1NFwf3V/aNl4v1keHIVAJbP9o6cC2WgmvxQimJ6Vs3145OJnSO5iQUtxRrBo6IxvTSq0+UtlVK1ZHRoc/NtCnE2BHB7OTcjpa6J+bkDPZw8DAcGmsXqol3YNBlcC+7GBuQkpHA/MGbUryPZiftTTxHizQCbCjA5WU09GCnpuQM9lDlKpVsGAJFk6p14pj43tpvUQcrlTKsFTsGxutQ67nE7Gzs2wKYbteLspFnOAV0xibeuYsywkYWiUfeB6OfWMhDLW8PRFbBIptgDU8Yy1UTMHQKW/3ai+wS4ZLYZYKV3H2DWb9Vux3Yn8c+7PYn8d+jXzC6t36NbwV7z/o2L/XEZ/zbN6p2N918FeMOstBGHnnyTPKu7QRjJ6tb0fepXX8uGdTIOImJVD88xSOKROYgq8uAoUpXOFRns04fvfOx0U+TGGSqClAa7HdYZrc270I5AvGeMPLe3ks5BWnAx4hyHyVIgNqPLC2Eu2z9g/a3a3WQmsZa8raWrzx+T20ik/arCBuH/IKG78UpS+vIzi5K/AlRgHuLp7cvaNSyr8UTcHdLcr01jqvKKoq0zBGdMWIAnoVGNGphWlMYv2JYGiCvZ8KIOVVn6mGgsU0CPGm8nI8ozlZqAUZaJ8s0CmytTpNtlIHZEpPIVusp5Jt1ZJsi55GltfTyTbrHsVyvKB70XAzJAM9g0zpmWQjug8NM2eRBXo2Gp45h6yq+9HwzAxZqAfQsHqWuhYRUJSJBqlQIZrbpnBtNI/CkWh+u0Xx1mgBxdVI2fhgpDFGi9qtdXBQgRpQeGVWUX5GUVa/MqyKbDaxOYbNMqzPMrq1M4jNNCw0rNeyArJBNb2t5qke3F2gpuFHrSSxrVSPWNawjGH9lm2hesTmGDbLsD7LNlM9YjMNCw3rtSxv6k2helNNvcDUSxNbS/WIZQ3LGNZv2UqqR2yOYbMM67NsMdUjNtOw0LBey5QZucE2DuE83BVqAX7kShPLGDZALGtYxrB+YqFhs4nNMWyWYX3EAlPPp3opU0+YepwYyIsMgHWt5H2vm9v7uySPpdzNdHKSV4T7RHD6muS6752Sbn9Xfe/eVX+G/s3huM27uT2nv32+rrv5+mvU7bP01r2RfYv+s6k47b7CdJ26fWYeuZn5F9XtY3fXjd1fL3nS/VzVyemT5BvffUI4/WdyU+/0/0medt/8ODl9IfnSvRU4/TeSD924O/1bcjPt9K9JvnYz7fRfSb6e6UbeycnJycnJyenXSpYB2G+TPN4tv+AjL3RLJ0mST7u5ux+XfPJPvz550/3JmtN3SB6d7gbHycnJyelPSR7phm/P5CbmNRR8fNARa0V8HQBuePHDkVqRsA9TER+fkhQ/eIVTHChGcSD3MobH2Gt8m7v4sr3CvxQJPE7QQ5XaH4+z5Xx7ijKZAWVy7IS3I4aZk50IW5KQKSZgCKQ8zhg9YEhOMDB6tR6+ol+V9wFfFojdik4AAA=='
export { open }
