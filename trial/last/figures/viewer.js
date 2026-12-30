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
const MAKIE = 'H4sIACCDNWsCA+2cTYwMQRTHX3VVzzTFbrPY2VkfVc0Bg4iDj5NZEXF0dDNjDbuYncns+MwksweCEwkSEZIxIiQubtxIXCQu4iAuxFEkEhISBwfvVTXLpBPic1B/sf969Xtd703n7c5ms9tQHC8zAGD7wgJvNptQYPg/3WwYYdRgjYLftIFHnOMS94A1C6Jpruix2c1YQAc14kNMnLIrcwBeyjG066aXE7w0tp/Xi2PAaeWPHKpW6pAyu+Oj8S4frozjalkuzTxgEAifwef/vFhTpvoAIKdN7xG9Psf9VMCabGjihJDpdyKbKpfKldohD3qGi+VSrbhtbF95e6k2DkLGGzv3FuvgD8RRFVm1NFwf3V/aNl4v1keHIVAJbP9o6cC2WgmvxQimJ6Vs3145OJnSO5iQUtxRrBo6IxvTSq0+UtlVK1ZHRoc/NtCnE2BHB7OTcjpa6J+bkDPZw8DAcGmsXqol3YNBlcC+7GBuQkpHA/MGbUryPZiftTTxHizQCbCjA5WU09GCnpuQM9lDlKpVsGAJFk6p14pj43tpvUQcrlTKsFTsGxutQ67nE7Gzs2wKYbteLspFnOAV0xibeuYsywkYWiUfeB6OfWMhDLW8PRFbBIptgDU8Yy1UTMHQKW/3ai+wS4ZLYZYKV3H2DWb9Vux3Yn8c+7PYn8d+jXzC6t36NbwV7z/o2L/XEZ/zbN6p2N918FeMOstBGHnnyTPKu7QRjJ6tb0fepXX8uGdTIOImJVD88xSOKROYgq8uAoUpXOFRns04fvfOx0U+TGGSqClAa7HdYZrc270I5AvGeMPLe3ks5BWnAx4hyHyVIgNqPLC2Eu2z9g/a3a3WQmsZa8raWrzx+T20ik/arCBuH/IKG78UpS+vIzi5K/AlRgHuLp7cvaNSyr8UTcHdLcr01jqvKKoq0zBGdMWIAnoVGNGphWlMYv2JYGiCvZ8KIOVVn6mGgsU0CPGm8nI8ozlZqAUZaJ8s0CmytTpNtlIHZEpPIVusp5Jt1ZJsi55GltfTyTbrHsVyvKB70XAzJAM9g0zpmWQjug8NM2eRBXo2Gp45h6yq+9HwzAxZqAfQsHqWuhYRUJSJBqlQIZrbpnBtNI/CkWh+u0Xx1mgBxdVI2fhgpDFGi9qtdXBQgRpQeGVWUX5GUVa/MqyKbDaxOYbNMqzPMrq1M4jNNCw0rNeyArJBNb2t5qke3F2gpuFHrSSxrVSPWNawjGH9lm2hesTmGDbLsD7LNlM9YjMNCw3rtSxv6k2helNNvcDUSxNbS/WIZQ3LGNZv2UqqR2yOYbMM67NsMdUjNtOw0LBey5QZucE2DuE83BVqAX7kShPLGDZALGtYxrB+YqFhs4nNMWyWYX3EAlPPp3opU0+YepwYyIsMgHWt5H2vm9v7uySPpdzNdHKSV4T7RHD6muS6752Sbn9Xfe/eVX+G/s3huM27uT2nv32+rrv5+mvU7bP01r2RfYv+s6k47b7CdJ26fWYeuZn5F9XtY3fXjd1fL3nS/VzVyemT5BvffUI4/WdyU+/0/0medt/8ODl9IfnSvRU4/TeSD924O/1bcjPt9K9JvnYz7fRfSb6e6UbeycnJycnJyenXSpYB2G+TPN4tv+AjL3RLJ0mST7u5ux+XfPJPvz550/3JmtN3SB6d7gbHycnJyelPSR7phm/P5CbmNRR8fNARa0V8HQBuePHDkVqRsA9TER+fkhQ/eIVTHChGcSD3MobH2Gt8m7v4sr3CvxQJPE7QQ5XaH4+z5Xx7ijKZAWVy7IS3I4aZk50IW5KQKSZgCKQ8zhg9YEhOMDB6tR6+ol+V9wFfFojdik4AAA=='
export { open }
