// Find the box around the part of a plot between two values of x: see `limits.jl`. A line and the edge of a triangle count up to the places where
// they cross these.
//
// `limits` has 7 words: the lower and the upper value of x, then what the shader finds, which is the highest `order` of -x, -y, x and y. The
// last word is for the host.

// The box around what this invocation has seen.
var<private> low = vec2f(1e38);
var<private> high = vec2f(-1e38);
// The group writes its result once, so that not every part of the plot waits for the same words.
var<workgroup> found: array<atomic<u32>, 4>;

// A whole number that has the same order as the decimal number. No number that a plot shows gives 0, which stands for "nothing yet".
fn order(x: f32) -> u32 {
  let bits = bitcast<u32>(x);
  return select(~bits, bits | 0x80000000u, bits < 0x80000000u);
}
fn left() -> f32 { return bitcast<f32>(atomicLoad(&limits[0])); }
fn right() -> f32 { return bitcast<f32>(atomicLoad(&limits[1])); }

fn add_box(from_place: vec2f, to_place: vec2f) {
  low = min(low, from_place);
  high = max(high, to_place);
}
fn add_segment(a: vec3f, b: vec3f) {
  if (!is_point(a) || !is_point(b) || max(a.x, b.x) < left() || min(a.x, b.x) > right()) { return; }
  var ends = vec2f(0, 1);
  if (a.x != b.x) { ends = clamp((vec2f(left(), right()) - a.x) / (b.x - a.x), vec2f(0), vec2f(1)); }
  let p = mix(a.xy, b.xy, ends.x);
  let q = mix(a.xy, b.xy, ends.y);
  add_box(min(p, q), max(p, q));
}

// A part is a segment of a line, a triangle or a marker, or the points of a line in 4096 slots of `thinning.wgsl`.
//#if FIRST
const PARTS = 16u;
fn count_of_parts() -> u32 { return select(max(position_count(), 1) - 1, position_count() / 2, plot.segments > 0); }
fn add(i: u32) {
  let first = select(i, 2 * i, plot.segments > 0);
  add_segment(position_at(first), position_at(first + 1));
}
//#end
//#if SECOND
const PARTS = 16u;
fn count_of_parts() -> u32 { return faces_count(); }
fn add(i: u32) {
  let corners = vec3u(faces_at(i));
  let a = position_at(corners.x);
  let b = position_at(corners.y);
  let c = position_at(corners.z);
  add_segment(a, b);
  add_segment(b, c);
  add_segment(c, a);
}
//#end
//#if THIRD
const PARTS = 16u;
fn count_of_parts() -> u32 { return position_count(); }
fn add(i: u32) {
  let p = position_at(i);
  if (is_point(p) && p.x >= left() && p.x <= right()) { add_box(p.xy, p.xy); }
}
//#end
//#if BLOCKS
// The boxes of the blocks are there already: see `thinning.wgsl`. Only a block that crosses `left` or `right` is cut into its smaller ones, and
// of the smallest, each segment counts.
const PARTS = 1u;
fn first_slot() -> u32 { return 64 * u32(plot.slots.x); }
fn count_of_parts() -> u32 { return (first_slot() + position_count() - 1) / SLOTS - first_slot() / SLOTS + 1; }
fn add(i: u32) {
  let end = first_slot() + position_count();
  var leaf = max(SLOTS * (first_slot() / SLOTS + i), first_slot()) / 16;
  let next_part = 256 * (first_slot() / SLOTS + i + 1);
  while (leaf < next_part && 16 * leaf < end) {
    var size = 0u;
    for (var level = 4i; level >= 0 && size == 0; level--) {
      let leaves = 1u << (2 * u32(level));
      if (leaf % leaves != 0) { continue; }
      let box = box_of(blocks[block_at(leaf, u32(level))]);
      let outside = box.high.x < left() || box.low.x > right();
      let inside = box.low.x >= left() && box.high.x <= right();
      // The sides of a box are rounded, so its points at the ends count.
      if (inside && !outside) {
        for (var k = 0u; k < 4; k++) {
          var point = 16 * leaf - first_slot() + box.ends[k];
          if (level > 0) { point = 16 * (leaf + box.ends[k]) - first_slot() + box_of(blocks[block_at(leaf + box.ends[k], 0)]).ends[k]; }
          let p = position_at(point).xy;
          add_box(p, p);
        }
      }
      if (inside || outside) { size = leaves; }
    }
    let first = 16 * leaf - first_slot();
    // The box has no segment to the next block.
    var k = first + 16 * size - 1;
    if (size == 0) { k = first; size = 1; }
    for (; k < min(first + 16 * size, position_count() - 1); k++) { add_segment(position_at(k), position_at(k + 1)); }
    leaf += size;
  }
}
//#end

@compute @workgroup_size(64) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  // Some graphics cards begin with what another computation has left here.
  if (local == 0) { for (var k = 0u; k < 4; k++) { atomicStore(&found[k], 0u); } }
  workgroupBarrier();
  let first = PARTS * (64 * group.x + local);
  for (var i = first; i < min(first + PARTS, count_of_parts()); i++) { add(i); }
  if (low.x <= high.x) {
    atomicMax(&found[0], order(-low.x));
    atomicMax(&found[1], order(-low.y));
    atomicMax(&found[2], order(high.x));
    atomicMax(&found[3], order(high.y));
  }
  workgroupBarrier();
  if (local == 0) {
    for (var k = 0u; k < 4; k++) { atomicMax(&limits[2 + k], atomicLoad(&found[k])); }
  }
}
