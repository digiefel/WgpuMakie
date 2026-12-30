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
const MAKIE = 'H4sIAIlTNWsCA+2cTYwMQRTHX3VVzzTFbrPY2VkfVc0Bg4iDj5NZEXF0dDNjDbuYncns+MwksweCEwkSEZIxIiQubtxIXCQu4iAuxFEkEhISBwfvVTXLpBPic1B/sf969Xtd703n7c5ms9tQHC8zAGD7wgJvNptQYPg/3WwYYdRgjYLftIFHnOMS94A1C6Jpruix2c1YQAc14kNMnLIrcwBeyjG066aXE7w0tp/Xi2PAaeWPHKpW6pAyu+Oj8S4frozjalkuzTxgEAifwef/vFhTpvoAIKdN7xG9Psf9VMCabGjihJDpdyKbKpfKldohD3qGi+VSrbhtbF95e6k2DkLGGzv3FuvgD8RRFVm1NFwf3V/aNl4v1keHIVAJbP9o6cC2WgmvxQimJ6Vs3145OJnSO5iQUtxRrBo6IxvTSq0+UtlVK1ZHRoc/NtCnE2BHB7OTcjpa6J+bkDPZw8DAcGmsXqol3YNBlcC+7GBuQkpHA/MGbUryPZiftTTxHizQCbCjA5WU09GCnpuQM9lDlKpVsGAJFk6p14pj43tpvUQcrlTKsFTsGxutQ67nE7Gzs2wKYbteLspFnOAV0xibeuYsywkYWiUfeB6OfWMhDLW8PRFbBIptgDU8Yy1UTMHQKW/3ai+wS4ZLYZYKV3H2DWb9Vux3Yn8c+7PYn8d+jXzC6t36NbwV7z/o2L/XEZ/zbN6p2N918FeMOstBGHnnyTPKu7QRjJ6tb0fepXX8uGdTIOImJVD88xSOKROYgq8uAoUpXOFRns04fvfOx0U+TGGSqClAa7HdYZrc270I5AvGeMPLe3ks5BWnAx4hyHyVIgNqPLC2Eu2z9g/a3a3WQmsZa8raWrzx+T20ik/arCBuH/IKG78UpS+vIzi5K/AlRgHuLp7cvaNSyr8UTcHdLcr01jqvKKoq0zBGdMWIAnoVGNGphWlMYv2JYGiCvZ8KIOVVn6mGgsU0CPGm8nI8ozlZqAUZaJ8s0CmytTpNtlIHZEpPIVusp5Jt1ZJsi55GltfTyTbrHsVyvKB70XAzJAM9g0zpmWQjug8NM2eRBXo2Gp45h6yq+9HwzAxZqAfQsHqWuhYRUJSJBqlQIZrbpnBtNI/CkWh+u0Xx1mgBxdVI2fhgpDFGi9qtdXBQgRpQeGVWUX5GUVa/MqyKbDaxOYbNMqzPMrq1M4jNNCw0rNeyArJBNb2t5qke3F2gpuFHrSSxrVSPWNawjGH9lm2hesTmGDbLsD7LNlM9YjMNCw3rtSxv6k2helNNvcDUSxNbS/WIZQ3LGNZv2UqqR2yOYbMM67NsMdUjNtOw0LBey5QZucE2DuE83BVqAX7kShPLGDZALGtYxrB+YqFhs4nNMWyWYX3EAlPPp3opU0+YepwYyIsMgHWt5H2vm9v7uySPpdzNdHKSV4T7RHD6muS6752Sbn9Xfe/eVX+G/s3huM27uT2nv32+rrv5+mvU7bP01r2RfYv+s6k47b7CdJ26fWYeuZn5F9XtY3fXjd1fL3nS/VzVyemT5BvffUI4/WdyU+/0/0medt/8ODl9IfnSvRU4/TeSD924O/1bcjPt9K9JvnYz7fRfSb6e6UbeycnJycnJyenXSpYB2G+TPN4tv+AjL3RLJ0mST7u5ux+XfPJPvz550/3JmtN3SB6d7gbHycnJyelPSR7phm/P5CbmNRR8fNARa0V8HQBuePHDkVqRsA9TER+fkhQ/eIVTHChGcSD3MobH2Gt8m7v4sr3CvxQJPE7QQ5XaH4+z5Xx7ijKZAWVy7IS3I4aZk50IW5KQKSZgCKQ8zhg9YEhOMDB6tR6+ol+V9wFfFojdik4AAA=='
export { open }
