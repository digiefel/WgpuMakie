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
const MAKIE = 'H4sIAOCoNWsCA+2cTYwMQRTHX3VVzzTFbrPY2VkfVc0Bg4iDj5NZEXF0dDNjDbuYncns+MwksweCEwkSEZIxIiQubtxIXCQu4iAuxFEkEhISBwfvVTXLpBPic1B/sf969Xtd703n7c5ms9tQHC8zAGD7wgJvNptQYPg/3WwYYdRgjYLftIFHnOMS94A1C6Jpruix2c1YQAc14kNMnLIrcwBeyjG066aXE7w0tp/Xi2PAaeWPHKpW6pAyu+Oj8S4frozjalkuzTxgEAifwef/vFhTpvoAIKdN7xG9Psf9VMCabGjihJDpdyKbKpfKldohD3qGi+VSrbhtbF95e6k2DkLGGzv3FuvgD8RRFVm1NFwf3V/aNl4v1keHIVAJbP9o6cC2WgmvxQimJ6Vs3145OJnSO5iQUtxRrBo6IxvTSq0+UtlVK1ZHRoc/NtCnE2BHB7OTcjpa6J+bkDPZw8DAcGmsXqol3YNBlcC+7GBuQkpHA/MGbUryPZiftTTxHizQCbCjA5WU09GCnpuQM9lDlKpVsGAJFk6p14pj43tpvUQcrlTKsFTsGxutQ67nE7Gzs2wKYbteLspFnOAV0xibeuYsywkYWiUfeB6OfWMhDLW8PRFbBIptgDU8Yy1UTMHQKW/3ai+wS4ZLYZYKV3H2DWb9Vux3Yn8c+7PYn8d+jXzC6t36NbwV7z/o2L/XEZ/zbN6p2N918FeMOstBGHnnyTPKu7QRjJ6tb0fepXX8uGdTIOImJVD88xSOKROYgq8uAoUpXOFRns04fvfOx0U+TGGSqClAa7HdYZrc270I5AvGeMPLe3ks5BWnAx4hyHyVIgNqPLC2Eu2z9g/a3a3WQmsZa8raWrzx+T20ik/arCBuH/IKG78UpS+vIzi5K/AlRgHuLp7cvaNSyr8UTcHdLcr01jqvKKoq0zBGdMWIAnoVGNGphWlMYv2JYGiCvZ8KIOVVn6mGgsU0CPGm8nI8ozlZqAUZaJ8s0CmytTpNtlIHZEpPIVusp5Jt1ZJsi55GltfTyTbrHsVyvKB70XAzJAM9g0zpmWQjug8NM2eRBXo2Gp45h6yq+9HwzAxZqAfQsHqWuhYRUJSJBqlQIZrbpnBtNI/CkWh+u0Xx1mgBxdVI2fhgpDFGi9qtdXBQgRpQeGVWUX5GUVa/MqyKbDaxOYbNMqzPMrq1M4jNNCw0rNeyArJBNb2t5qke3F2gpuFHrSSxrVSPWNawjGH9lm2hesTmGDbLsD7LNlM9YjMNCw3rtSxv6k2helNNvcDUSxNbS/WIZQ3LGNZv2UqqR2yOYbMM67NsMdUjNtOw0LBey5QZucE2DuE83BVqAX7kShPLGDZALGtYxrB+YqFhs4nNMWyWYX3EAlPPp3opU0+YepwYyIsMgHWt5H2vm9v7uySPpdzNdHKSV4T7RHD6muS6752Sbn9Xfe/eVX+G/s3huM27uT2nv32+rrv5+mvU7bP01r2RfYv+s6k47b7CdJ26fWYeuZn5F9XtY3fXjd1fL3nS/VzVyemT5BvffUI4/WdyU+/0/0medt/8ODl9IfnSvRU4/TeSD924O/1bcjPt9K9JvnYz7fRfSb6e6UbeycnJycnJyenXSpYB2G+TPN4tv+AjL3RLJ0mST7u5ux+XfPJPvz550/3JmtN3SB6d7gbHycnJyelPSR7phm/P5CbmNRR8fNARa0V8HQBuePHDkVqRsA9TER+fkhQ/eIVTHChGcSD3MobH2Gt8m7v4sr3CvxQJPE7QQ5XaH4+z5Xx7ijKZAWVy7IS3I4aZk50IW5KQKSZgCKQ8zhg9YEhOMDB6tR6+ol+V9wFfFojdik4AAA=='
export { open }
