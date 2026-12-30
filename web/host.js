// The host of the viewer in a browser. It runs the commands of the viewer core with WebGPU, and knows nothing about plots.
// `commands.jl` explains the commands, which arrive as rows of 32-bit words: an operation, the number of its arguments, and
// the arguments.

const U = GPUBufferUsage, FORMATS = [null, 'rgba8unorm', 'depth32float', 'r32float', 'r32uint', 'rg32uint', 'rgba16float', 'stencil8', 'depth24plus-stencil8', 'r8unorm']
const over = { srcFactor: 'one', dstFactor: 'one-minus-src-alpha' }, sum = { srcFactor: 'one', dstFactor: 'one' }, under = { srcFactor: 'one-minus-dst-alpha', dstFactor: 'one' }, keep = { srcFactor: 'zero', dstFactor: 'one' }, empty = { srcFactor: 'zero', dstFactor: 'zero' }, through = { srcFactor: 'zero', dstFactor: 'one-minus-src' }
// `TAKES_TURNS`, `ONE_FRAME` and `ONE_PASS` of `commands.jl`.
const TAKES_TURNS = 0x10000, ONE_FRAME = 0x10000, ONE_PASS = 0x20000
// What asks for a texture without memory, for `ONE_PASS`. Safari 27.1 and 27.2 lose the graphics card with it (https://github.com/pixijs/pixijs/issues/12344), and
// an app that shows webpages with Safari's engine doesn't say its version. There, and in browsers that don't have it, such a texture takes memory.
const LOSES_CARD = /AppleWebKit(?!.*(Chrome|Version\/(?!27\.[12]\b)))/
const WITHOUT_MEMORY = LOSES_CARD.test(globalThis.navigator?.userAgent) ? 0 : GPUTextureUsage.TRANSIENT_ATTACHMENT ?? 0
const BLENDS = [undefined, { color: over, alpha: over }, { color: sum, alpha: sum }, { color: under, alpha: under }, { color: empty, alpha: empty }, { color: through, alpha: through }, { color: over, alpha: empty }, { color: over, alpha: keep }]
// How a pixel compares 0 with its counter, for the last five tests of `DepthTest`. With the last two, only the front of a triangle counts.
const COUNTS_DOWN = { compare: 'less', passOp: 'decrement-clamp' }
const COUNTERS = { 3: COUNTS_DOWN, 4: { compare: 'equal' }, 5: COUNTS_DOWN, 6: COUNTS_DOWN, 7: COUNTS_DOWN }
const READS = [
  { buffer: { type: 'uniform' } }, { buffer: { type: 'read-only-storage' } }, { buffer: { type: 'storage' } }, { texture: {} },
  { texture: { sampleType: 'depth' } }, { texture: { sampleType: 'depth', multisampled: true } },
  { texture: { viewDimension: '3d' } }, { storageTexture: { format: 'r32float', viewDimension: '3d' } }, { sampler: {} }, { texture: { multisampled: true, sampleType: 'unfilterable-float' } },
]

/** The graphics card, which all figures share. */
let card
// The pipelines of all figures, by all that makes them.
const pipelines = new Map()
// Those of them that can draw several plots, with their `Coverage` in `commands.jl`: six words for the class, what the plots may have, and what they may lack.
const shared = []
const covers = (one, other) => one.every((word, i) => i < 2 ? word === other[i] : !(other[i] & ~word))
// The textures that count only within one frame, by their settings. All canvases of one size use the same, and `users` says how many do.
const textures = new Map()
function borrow(device, settings) {
  const key = JSON.stringify(settings), known = textures.get(key)
  if (known) return known.users++, known
  const texture = Object.assign(device.createTexture(settings), { key, users: 1 })
  textures.set(key, texture)
  return texture
}
// Give back the memory of a texture, once no other canvas uses it.
function letGo(texture) {
  if (!texture || --texture.users > 0) return
  if (textures.get(texture.key) === texture) textures.delete(texture.key)
  // Most have 4 bytes for each of their samples.
  hint(4 * texture.width * texture.height * texture.depthOrArrayLayers * texture.sampleCount)
  texture.destroy()
}
// Safari keeps the memory of a deleted buffer or texture until its garbage collector has removed all groups that read it. The collector doesn't know how much memory
// they hold (https://bugs.webkit.org/show_bug.cgi?id=283321), and can wait for minutes. So once much was deleted, make it run. Firefox has the same fault. Chrome, the only one with
// `userAgentData`, gives the memory back at once.
const MUCH = 2 ** 27, isLate = !globalThis.navigator?.userAgentData
let deleted = 0, isCollecting = false
export function hint(bytes, least = MUCH) {
  deleted += bytes
  if (deleted < least || isCollecting || !isLate) return
  deleted = 0
  collect()
}
// The collector runs after a webpage has asked for much memory. So ask for blocks that nobody keeps, until it has run. They stay empty, and take no memory themselves.
// Most runs look only at objects made since the last one, but the groups are older. An object that was there during one run goes away only in a run that looks at all.
async function collect() {
  isCollecting = true
  let old = {}
  const first = new WeakRef({}), last = new WeakRef(old)
  // A browser with too little room for a block needs no hint.
  try {
    for (let n = 0; n < 24 && last.deref(); n++) {
      new ArrayBuffer(2 ** 30)
      await new Promise(done => setTimeout(done, 50))
      if (!first.deref()) old = undefined
    }
  } catch {}
  isCollecting = false
}
export function device(fail = console.error) {
  return card ??= (async () => {
    const adapter = await navigator.gpu?.requestAdapter()
    if (!adapter) throw new Error('This browser cannot draw with WebGPU.')
    const { maxStorageBufferBindingSize, maxBufferSize } = adapter.limits
    const requiredFeatures = adapter.features.has('float32-filterable') ? ['float32-filterable'] : []
    const device = await adapter.requestDevice({ requiredFeatures, requiredLimits: { maxStorageBufferBindingSize, maxBufferSize } })
    device.onuncapturederror = e => fail(e.error.message)
    // After a reset of the graphics card, the next figure asks for the card again, and compiles its shaders for it.
    device.lost.then(() => { device.isLost = true; card = undefined; pipelines.clear(); textures.clear(); shared.length = 0 })
    return device
  })()
}

/**
 * Runs lists of commands for one canvas. `arrays` has the bytes of the arrays that the commands fill buffers from, by number.
 * `ready` is called when a shader is compiled, so that the figure can be drawn again with what was left out until then.
 */
export class Host {
  constructor(device, canvas, ready, fail) {
    Object.assign(this, { device, canvas, ready, fail, arrays: new Map(), buffers: new Map(), textures: new Map(), pipelines: new Map(), groups: new Map(), turn: 0, newest: new Map() })
    this.context = canvas.getContext('webgpu')
    this.format = navigator.gpu.getPreferredCanvasFormat()
    this.configure()
  }

  configure(alphaMode = 'opaque') { this.context.configure({ device: this.device, format: this.format, alphaMode }) }

  // Draw an empty frame, through which the webpage shows, until `configure` ends that.
  clear() {
    this.configure('premultiplied')
    const encoder = this.device.createCommandEncoder()
    encoder.beginRenderPass({ colorAttachments: [{ view: this.context.getCurrentTexture().createView(), loadOp: 'clear', storeOp: 'store' }] }).end()
    this.device.queue.submit([encoder.finish()])
  }

  /**
   * Run commands. New shaders begin to compile first. `isHidden` then gets the pipelines that the commands use. If it says so, the frame goes to a texture
   * that nobody sees, and the canvas keeps the one before. Returns what `isHidden` said.
   */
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

  // Let the next frames go to a texture that nobody sees, or to the canvas again. A browser gives back a texture that is only forgotten much later, and `compile`
  // draws dozens of such frames, each as large as the canvas. So they share one texture.
  hide(hides) {
    const { width, height } = this.canvas
    if (hides && this.hidden?.width === width && this.hidden.height === height) return
    letGo(this.hidden)
    this.hidden = hides ? borrow(this.device, { size: [width, height], format: this.format, usage: GPUTextureUsage.RENDER_ATTACHMENT }) : undefined
  }

  /** The `count` words of a buffer after the first `from`, as the commands so far leave them. The graphics card gives them some time later. */
  async read(id, count, from = 0) {
    const copy = this.device.createBuffer({ size: 4 * count, usage: U.MAP_READ | U.COPY_DST }), encoder = this.device.createCommandEncoder()
    encoder.copyBufferToBuffer(this.buffer(id), 4 * from, copy, 0, 4 * count)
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

  // Start to compile a shader. The browser gets all shaders of a frame together, and can compile them side by side.
  // The figures share their pipelines: one that another figure has asked for, or that covers what this one needs, is not compiled again.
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
  /** Whether one of these pipelines is still being compiled, or any that the figure asked for. */
  isCompiling(pipelines = [...this.pipelines.values()]) { return pipelines.some(({ made, failed }) => !made && !failed) }
  /** Resolves when all shaders that the figure asked for are compiled. */
  compiled() { return Promise.all([...this.pipelines.values()].map(pipeline => pipeline.compiled)) }

  /** Give the memory on the graphics card back. */
  close() {
    this.hide(false)
    for (const copies of this.buffers.values()) copies.forEach(buffer => buffer.destroy())
    for (const { texture } of this.textures.values()) letGo(texture)
  }

  // The graphics card works on a frame while the page sends the next one, which must not write where the card still reads. So each buffer that changes
  // often exists twice, and each group that reads one too, and the frames take turns: see "Two copies" in `host.jl`. `newest` has the copy with the newest values of
  // each such buffer that differ in the other copy.
  buffer(id) { const copies = this.buffers.get(id); return copies[this.turn % copies.length] }
  // The copy for new values.
  written(id) { if (this.buffers.get(id).length > 1) this.newest.set(id, this.turn); return this.buffer(id) }
  group(id) { const { copies } = this.groups.get(id); return copies[this.turn % copies.length] }
  // Forget the groups that read a buffer or a texture, because it goes away. The core makes new ones before it uses them.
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

  /**
   * The list of commands for the graphics card, which begins with the first one. Many runs have none, because they only write values. Safari takes the graphics card
   * away from a page after 1000 lists that were never handed in.
   */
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

// The operations, in the order of `Operation` in `commands.jl`. Each gets its arguments as whole and as decimal numbers.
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
    // WebGPU writes whole words only.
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
      // All corners get the same number, because the next one is 0 bytes further.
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
// Those that run a pipeline, whose number comes first.
const USES = new Set(OPERATIONS.filter(operation => operation?.name.startsWith('DRAW') || operation?.name.startsWith('DISPATCH')))

// Start to draw with a pipeline, if its shader is compiled.
Host.prototype.use = function (pipeline, group) {
  const { made } = this.pipelines.get(pipeline)
  if (made) { this.pass.setPipeline(made); this.pass.setBindGroup(0, this.group(group)) }
  return !!made
}
