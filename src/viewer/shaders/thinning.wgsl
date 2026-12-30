// Choose the points to draw of a line. A screen has only a few thousand pixels from one side to the other, so most points of a long
// line change nothing.
//
// The line is cut into *blocks* of 16 points in a row, and four blocks make a larger one, up to 4096 points. A block that is narrower than
// half a pixel, from left to right or from the bottom to the top, is drawn with four points: its first and last, and the two at its ends in
// the other direction. The line through the block covers all between these ends, so it looks the same. If the points have colors of their own, they also
// have to be the same in the whole block, or the color between two of the four points would be wrong. A block that is narrower than half a pixel in both
// directions is a dot, and is drawn with four points whatever its colors are. Any other block is cut into its smaller ones, and of the smallest, all
// points are drawn.
//
//         │ highest point                    a block of 256 points, 0.3 pixels wide:
//      ╷  │  ╷                               all its points lie on the line between
//      │╷ │ ╷│                               the highest and the lowest one
//      ││╷│╷││
//      ╵│╵│╵│╵
//       ╵ │ ╵
//         │ lowest point
//
// A flat end of the line can move by less than half the line's width: with all its points, the round joints of the last short segments
// reach past the end, and with fewer points the end is where `cap` puts it.
//
// The blocks stay as long as the points do (`BLOCKS`). The choice is new for each zoom or pan (`CHOOSES`).

// A block in the buffer. The box around ten million points would take much memory, so there are only the numbers of the points at its ends, counted from the start of
// the 4096 points: the left and the right one, and the lower and the upper one, each in 12 bits.
struct Block { x: u32, y: u32 }
// The highest bit of `x` says that a point of the block is missing, which cuts the line, the next one that all are, and the third that two of its points
// differ in color.
const GAP = 0x80000000u;
const EMPTY = 0x40000000u;
const MIXED = 0x20000000u;
struct Box {
  // The box around the points, without those that are missing.
  low: vec2f,
  high: vec2f,
  // The numbers of the points at the left, the right, the lower and the upper end.
  ends: vec4u,
  has_gap: bool,
  is_mixed: bool,
}
// `block` is one of the 4096 points from `start` on.
fn box_of(block: Block, start: u32) -> Box {
  let has_gap = (block.x & GAP) != 0;
  let ends = start + vec4u(block.x & 4095, (block.x >> 12) & 4095, block.y & 4095, block.y >> 12);
  let is_mixed = (block.x & MIXED) != 0;
  if ((block.x & EMPTY) != 0) { return Box(vec2f(1e38), vec2f(-1e38), ends, has_gap, is_mixed); }
  return Box(vec2f(position_at(ends.x).x, position_at(ends.z).y), vec2f(position_at(ends.y).x, position_at(ends.w).y), ends, has_gap, is_mixed);
}
// Of 4096 points: 256 blocks of 16, then 64 of 64, 16 of 256, 4 of 1024 and one of all.
const POINTS = 4096u;
const BLOCKS_EACH = 341u;
// Where the blocks of 16 * 4^level points begin.
fn level_start(level: u32) -> u32 { return (1024u - (1024u >> (2 * level))) / 3; }

//#if BLOCKS
fn joined(a: Box, b: Box) -> Box {
  let lower = b.low < a.low;
  let higher = b.high > a.high;
  let ends = select(a.ends, b.ends, vec4<bool>(lower.x, higher.x, lower.y, higher.y));
  // All points of a box that isn't mixed have one color, so one point of each tells whether the two boxes have the same.
  let both = a.low.x <= a.high.x && b.low.x <= b.high.x;
  let is_mixed = a.is_mixed || b.is_mixed || (both && any(color_at(a.ends.x) != color_at(b.ends.x)));
  return Box(select(a.low, b.low, lower), select(a.high, b.high, higher), ends, a.has_gap || b.has_gap, is_mixed);
}
fn block_of(box: Box) -> Block {
  let ends = box.ends & vec4u(4095);
  return Block(ends.x | (ends.y << 12) | select(0u, GAP, box.has_gap) | select(0u, EMPTY, box.low.x > box.high.x) | select(0u, MIXED, box.is_mixed), ends.z | (ends.w << 12));
}

@compute @workgroup_size(256) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  let start = POINTS * group.x;
  let own = BLOCKS_EACH * group.x;
  var box = Box(vec2f(1e38), vec2f(-1e38), vec4u(0), false, false);
  for (var i = start + 16 * local; i < min(start + 16 * local + 16, position_count()); i++) {
    let p = position_at(i);
    if (is_point(p)) { box = joined(box, Box(p.xy, p.xy, vec4u(i), false, false)); } else { box.has_gap = true; }
  }
  blocks[own + local] = block_of(box);
  var count = 256u;
  var first = own;
  while (count > 1) {
    storageBarrier();
    let next = first + count;
    count = count / 4;
    if (local < count) {
      let from_block = first + 4 * local;
      box = box_of(blocks[from_block], start);
      for (var i = 1u; i < 4; i++) { box = joined(box, box_of(blocks[from_block + i], start)); }
      blocks[next + local] = block_of(box);
    }
    first = next;
  }
}
//#end

//#if CHOOSES
const NARROW = 0.5;
// The part of the line that shows, with room for the width of the line, and the pixels of a unit of the data. `large.jl` draws all points
// if the camera turns the line.
struct Shown {
  low: vec2f,
  high: vec2f,
  scale: vec2f,
}
fn shown_part() -> Shown {
  let origin = to_clip(vec3f(0)).xy;
  let unit = vec2f((scene.to_clip[u32(plot.space)] * plot.model[0]).x, (scene.to_clip[u32(plot.space)] * plot.model[1]).y);
  let edge = 1 + 2 * (2 + scene.px * plot.width) / scene.size;
  let a = (-edge - origin) / unit;
  let b = (edge - origin) / unit;
  return Shown(min(a, b), max(a, b), 0.5 * scene.size * abs(unit));
}

// The bits of the 32 points from `start` on, if the point `i` is one of them.
fn bit_of(i: u32, start: u32) -> u32 { return select(0u, 1u << (i - start), i >= start && i < start + 32); }

// The bits of the 16 points in the smallest block `leaf`, for the word of 32 points that begins at `start`.
fn chosen(leaf: u32, start: u32, shown: Shown) -> u32 {
  let own = BLOCKS_EACH * (leaf / 256);
  let place = leaf % 256;
  let last_point = position_count() - 1;
  for (var level = 4i; level >= 0; level--) {
    let box = box_of(blocks[own + level_start(u32(level)) + (place >> (2 * u32(level)))], POINTS * (leaf / 256));
    let size = 16u << (2 * u32(level));
    let first = (16 * leaf) & ~(size - 1);
    let ends = bit_of(first, start) | bit_of(min(first + size - 1, last_point), start);
    // The line between two points of a block stays inside its box.
    if (any(box.low > shown.high) || any(box.high < shown.low)) { return ends; }
    let narrow = (box.high - box.low) * shown.scale < vec2f(NARROW);
    if (!box.has_gap && narrow.x && (narrow.y || !box.is_mixed)) { return ends | bit_of(box.ends.z, start) | bit_of(box.ends.w, start); }
    if (!box.has_gap && narrow.y && !box.is_mixed) { return ends | bit_of(box.ends.x, start) | bit_of(box.ends.y, start); }
  }
  // All points of the block.
  let points = min(16u, last_point + 1 - 16 * leaf);
  return ((1u << points) - 1) << (16 * leaf - start);
}

@compute @workgroup_size(32) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  let word = 32 * group.x + local;
  let start = 32 * word;
  let shown = shown_part();
  var chosen_points = 0u;
  if (start < position_count()) { chosen_points = chosen(2 * word, start, shown); }
  if (start + 16 < position_count()) { chosen_points |= chosen(2 * word + 1, start, shown); }
  bits[word] = chosen_points;
}
//#end
