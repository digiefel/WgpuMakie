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
const MAKIE = 'H4sIANmkNWsCA+2cTYwMQRTHX3VVzzTFbrPY2VkfVc0Bg4iDj5NZEXF0dDNjDbuYncns+MwksweCEwkSEZIxIiQubtxIXCQu4iAuxFEkEhISBwfvVTXLpBPic1B/sf969Xtd703n7c5ms9tQHC8zAGD7wgJvNptQYPg/3WwYYdRgjYLftIFHnOMS94A1C6Jpruix2c1YQAc14kNMnLIrcwBeyjG066aXE7w0tp/Xi2PAaeWPHKpW6pAyu+Oj8S4frozjalkuzTxgEAifwef/vFhTpvoAIKdN7xG9Psf9VMCabGjihJDpdyKbKpfKldohD3qGi+VSrbhtbF95e6k2DkLGGzv3FuvgD8RRFVm1NFwf3V/aNl4v1keHIVAJbP9o6cC2WgmvxQimJ6Vs3145OJnSO5iQUtxRrBo6IxvTSq0+UtlVK1ZHRoc/NtCnE2BHB7OTcjpa6J+bkDPZw8DAcGmsXqol3YNBlcC+7GBuQkpHA/MGbUryPZiftTTxHizQCbCjA5WU09GCnpuQM9lDlKpVsGAJFk6p14pj43tpvUQcrlTKsFTsGxutQ67nE7Gzs2wKYbteLspFnOAV0xibeuYsywkYWiUfeB6OfWMhDLW8PRFbBIptgDU8Yy1UTMHQKW/3ai+wS4ZLYZYKV3H2DWb9Vux3Yn8c+7PYn8d+jXzC6t36NbwV7z/o2L/XEZ/zbN6p2N918FeMOstBGHnnyTPKu7QRjJ6tb0fepXX8uGdTIOImJVD88xSOKROYgq8uAoUpXOFRns04fvfOx0U+TGGSqClAa7HdYZrc270I5AvGeMPLe3ks5BWnAx4hyHyVIgNqPLC2Eu2z9g/a3a3WQmsZa8raWrzx+T20ik/arCBuH/IKG78UpS+vIzi5K/AlRgHuLp7cvaNSyr8UTcHdLcr01jqvKKoq0zBGdMWIAnoVGNGphWlMYv2JYGiCvZ8KIOVVn6mGgsU0CPGm8nI8ozlZqAUZaJ8s0CmytTpNtlIHZEpPIVusp5Jt1ZJsi55GltfTyTbrHsVyvKB70XAzJAM9g0zpmWQjug8NM2eRBXo2Gp45h6yq+9HwzAxZqAfQsHqWuhYRUJSJBqlQIZrbpnBtNI/CkWh+u0Xx1mgBxdVI2fhgpDFGi9qtdXBQgRpQeGVWUX5GUVa/MqyKbDaxOYbNMqzPMrq1M4jNNCw0rNeyArJBNb2t5qke3F2gpuFHrSSxrVSPWNawjGH9lm2hesTmGDbLsD7LNlM9YjMNCw3rtSxv6k2helNNvcDUSxNbS/WIZQ3LGNZv2UqqR2yOYbMM67NsMdUjNtOw0LBey5QZucE2DuE83BVqAX7kShPLGDZALGtYxrB+YqFhs4nNMWyWYX3EAlPPp3opU0+YepwYyIsMgHWt5H2vm9v7uySPpdzNdHKSV4T7RHD6muS6752Sbn9Xfe/eVX+G/s3huM27uT2nv32+rrv5+mvU7bP01r2RfYv+s6k47b7CdJ26fWYeuZn5F9XtY3fXjd1fL3nS/VzVyemT5BvffUI4/WdyU+/0/0medt/8ODl9IfnSvRU4/TeSD924O/1bcjPt9K9JvnYz7fRfSb6e6UbeycnJycnJyenXSpYB2G+TPN4tv+AjL3RLJ0mST7u5ux+XfPJPvz550/3JmtN3SB6d7gbHycnJyelPSR7phm/P5CbmNRR8fNARa0V8HQBuePHDkVqRsA9TER+fkhQ/eIVTHChGcSD3MobH2Gt8m7v4sr3CvxQJPE7QQ5XaH4+z5Xx7ijKZAWVy7IS3I4aZk50IW5KQKSZgCKQ8zhg9YEhOMDB6tR6+ol+V9wFfFojdik4AAA=='
export { open }
