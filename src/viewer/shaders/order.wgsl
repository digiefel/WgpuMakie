// Sort the pieces of several plots by their distance: see `order.jl`. `list` has their distances from `distances.wgsl`, plot by plot.
//
// A piece gets a *key* of 16 bits, and a small key is drawn early. If the pieces belong to several plots, the space between the nearest and the farthest
// piece is cut into slices, and the pieces of a slice are drawn plot by plot:
//
//     bits of the key     slice     plot     depth within the slice
//     one plot            0         0        16
//     two plots           6         1        9
//     eight plots         5         3        8
//
// With `is_backwards`, the nearest piece comes first. Then all bits of the keys are turned round, and the first round reads the pieces from the last one on.
//
// The keys are sorted by their lower 8 bits, the *digit*, and then by their upper 8 bits. Pieces with the same digit keep their order. So of two
// at the same depth, the later one is on top. Three steps sort by one digit, for *blocks* of 4096 pieces each:
//
//     COUNT     count the pieces of each digit in each block                               block 1:  3  0  5     block 2:  1  2  0
//     ADD       for each digit and block, the place of the first such piece in the list    block 1:  0  4  6     block 2:  3  4  11
//     PLACE     each piece goes to the next place of its digit and block
//
// The first round reads `list` and writes `packed`, whose words have the upper digit of a piece and its number. The second round reads those and writes the
// numbers of the pieces into `list`. The first 256 words of `list` say where the pieces of each upper digit begin.

struct Places {
  count: u32,
  // 1 if the nearest piece comes first.
  is_backwards: u32,
  plot_bits: u32,
  slice_bits: u32,
  // The place of the first piece of each plot, and the number of pieces for all places after the last plot.
  firsts: array<vec4u, 64>,
  // How often each piece of a plot is drawn, times 8: 12 is once, and a square for every second one (see `shapes.wgsl`). 0 is for a plot that is drawn as a
  // single long piece of triangles.
  eighths: array<vec4u, 64>,
}
@group(0) @binding(0) var<uniform> places: Places;
@group(0) @binding(1) var<storage, read_write> list: array<u32>;
@group(0) @binding(2) var<storage, read_write> packed: array<u32>;
// The two numbers of `distances.wgsl`, how many pieces are drawn, a free word, where the pieces of each digit begin, and the counts, digit by digit.
@group(0) @binding(3) var<storage, read_write> distances: array<u32>;
// Five numbers for each upper digit, which draw the run of pieces that begins there: see `order.jl`.
@group(0) @binding(4) var<storage, read_write> draws: array<u32>;

const RUNS = 256u;
const MISSING = 0xffffffffu;
const IN_FRONT = 0u;
const BLOCK = 4096u;
const STARTS = 4u;
const COUNTS = 260u;

const COUNT = 1u;
const ADD = 2u;

fn to_distance(bits: u32) -> f32 { return bitcast<f32>(select(~bits, bits & 0x7fffffffu, bits >= 0x80000000u)); }
fn blocks() -> u32 { return (places.count + BLOCK - 1) / BLOCK; }
fn first_of(place: u32) -> u32 { return places.firsts[place / 4][place % 4]; }

fn key_of(piece: u32) -> u32 {
  let own = list[RUNS + piece];
  let levels = 1u << (16 - places.plot_bits);
  var level = levels - 1;
  if (own != IN_FRONT) {
    let nearest = to_distance(~distances[0]);
    let farthest = to_distance(distances[1]);
    level = min(u32((farthest - to_distance(own)) / max(farthest - nearest, 1e-30) * f32(levels)), levels - 1);
  }
  // The last plot that begins before the piece.
  var plot = 0u;
  for (var step = (1u << places.plot_bits) / 2; step > 0; step /= 2) {
    if (first_of(plot + step) <= piece) { plot += step; }
  }
  let within = 16 - places.plot_bits - places.slice_bits;
  return ((level >> within) << (16 - places.slice_bits)) | (plot << within) | (level & ((1u << within) - 1));
}

// The plot whose pieces have this upper digit.
fn plot_of(digit: u32) -> u32 { return ((digit ^ (0xff * places.is_backwards)) >> (8 - places.plot_bits - places.slice_bits)) & ((1u << places.plot_bits) - 1); }

// What the round has at the place `i`: a piece and its digit, or `MISSING`.
struct Entry { digit: u32, value: u32 }
fn entry_at(i: u32, is_second: bool) -> Entry {
  if (is_second) {
    if (i >= distances[2]) { return Entry(MISSING, 0); }
    let word = packed[i];
    let digit = word >> 24;
    return Entry(digit, (word & 0xffffff) - first_of(plot_of(digit)));
  }
  if (i >= places.count) { return Entry(MISSING, 0); }
  let piece = select(i, places.count - 1 - i, places.is_backwards == 1);
  if (list[RUNS + piece] == MISSING) { return Entry(MISSING, 0); }
  let key = key_of(piece) ^ (0xffff * places.is_backwards);
  return Entry(key & 0xff, ((key >> 8) << 24) | piece);
}

var<workgroup> counts: array<atomic<u32>, 256>;
var<workgroup> starts: array<u32, 256>;
// A bit for each of 256 pieces next to each other: 8 words for each value of the upper half of the digit, and then for each value of the lower half. The pieces
// with the same digit have a bit in both. With 8 words for each digit, DirectX takes half a minute to compile this shader.
var<workgroup> halves: array<atomic<u32>, 256>;

@compute @workgroup_size(256) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32, @builtin(num_workgroups) workgroups: vec3u) {
  // The number of rows of workgroups says which step this is, and only the first row works.
  let is_second = workgroups.y > 3;
  let step = select(workgroups.y, workgroups.y - 3, is_second);
  // How many times 256 pieces the block has. DirectX refuses the shader if this is computed later.
  let parts = min((places.count - BLOCK * group.x + 255) / 256, BLOCK / 256);
  if (group.y > 0) { return; }

  if (step == COUNT) {
    // The software graphics card of Mesa doesn't empty the memory of a workgroup.
    atomicStore(&counts[local], 0);
    workgroupBarrier();
    for (var i = BLOCK * group.x + local; i < BLOCK * (group.x + 1); i += 256) {
      let entry = entry_at(i, is_second);
      if (entry.digit != MISSING) { atomicAdd(&counts[entry.digit], 1); }
    }
    workgroupBarrier();
    // Windows' software graphics card crashes if each invocation reads one of the numbers here, so the first one reads them all.
    if (local == 0) {
      for (var digit = 0u; digit < 256; digit++) { distances[COUNTS + blocks() * digit + group.x] = atomicLoad(&counts[digit]); }
    }
    return;
  }

  if (step == ADD) {
    // Each invocation has a digit.
    var sum = 0u;
    for (var block = 0u; block < blocks(); block++) {
      let at = COUNTS + blocks() * local + block;
      let own = distances[at];
      distances[at] = sum;
      sum += own;
    }
    starts[local] = sum;
    workgroupBarrier();
    if (local == 0) { add_digits(is_second); }
    return;
  }

  starts[local] = distances[STARTS + local] + distances[COUNTS + blocks() * local + group.x];
  let bit = 1u << (local % 32);
  for (var part = 0u; part < parts; part++) {
    atomicStore(&halves[local], 0);
    workgroupBarrier();
    let entry = entry_at(BLOCK * group.x + 256 * part + local, is_second);
    let is_there = entry.digit != MISSING;
    let upper = 8 * ((entry.digit >> 4) & 15);
    let lower = 128 + 8 * (entry.digit & 15);
    if (is_there) {
      atomicOr(&halves[upper + local / 32], bit);
      atomicOr(&halves[lower + local / 32], bit);
    }
    workgroupBarrier();
    // Count the pieces before this one that have the same digit, and find out whether this is the last one.
    var at = 0u;
    var later = 0u;
    if (is_there) {
      at = starts[entry.digit];
      for (var k = 0u; k < 8; k++) {
        let word = atomicLoad(&halves[upper + k]) & atomicLoad(&halves[lower + k]);
        let before = select(select(0u, bit - 1, k == local / 32), 0xffffffffu, k < local / 32);
        at += countOneBits(word & before);
        later |= word & ~before & select(0xffffffffu, ~bit, k == local / 32);
      }
      if (is_second) { list[RUNS + at] = entry.value; } else { packed[at] = entry.value; }
    }
    workgroupBarrier();
    if (is_there && later == 0) { starts[entry.digit] = at + 1; }
    workgroupBarrier();
  }
}

fn add_digits(is_second: bool) {
  var sum = 0u;
  for (var digit = 0u; digit < 256; digit++) {
    let own = starts[digit];
    distances[STARTS + digit] = sum;
    starts[digit] = sum;
    sum += own;
  }
  distances[2] = sum;
  if (!is_second) { return; }
  // The next frame looks for the nearest and the farthest piece again.
  distances[0] = 0;
  distances[1] = 0;
  let width = 1u << (8 - places.plot_bits - places.slice_bits);
  for (var digit = 0u; digit < 256; digit += width) {
    list[digit] = starts[digit];
    var stop = sum;
    if (digit + width < 256) { stop = starts[digit + width]; }
    let count = stop - starts[digit];
    let plot = plot_of(digit);
    let eighths = places.eighths[plot / 4][plot % 4];
    if (eighths == 0) {
      draws[5 * digit] = 3 * count;
      draws[5 * digit + 1] = 1;
      draws[5 * digit + 2] = 3 * starts[digit];
    } else {
      draws[5 * digit + 1] = eighths * count / 8;
    }
  }
}
