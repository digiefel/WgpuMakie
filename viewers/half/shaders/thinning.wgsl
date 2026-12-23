// Choose the points to draw of a large line. A screen has only a few thousand pixels from one side to the other, so most points of such a
// line change nothing.
//
// The line is cut into *blocks* of 16 points in a row, and four blocks make a larger one, up to 4096 points. A block that is narrower than
// half a pixel, from left to right or from the bottom to the top, is drawn with four points: its first and last, and the two at its ends in
// the other direction. The line through the block covers all between these ends, so it looks the same. Any other block is cut
// into its smaller ones, and of the smallest, all points are drawn.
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

struct Block {
  // The box around the points, without those that are missing.
  low: vec2f,
  high: vec2f,
  // The numbers of the points at the left, the right, the lower and the upper end. In the first one, the highest bit says that a point
  // of the block is missing, which cuts the line.
  ends: vec4u,
}
const GAP = 0x80000000u;
// Of 4096 points: 256 blocks of 16, then 64 of 64, 16 of 256, 4 of 1024 and one of all.
const POINTS = 4096u;
const BLOCKS_EACH = 341u;
// Where the blocks of 16 * 4^level points begin.
fn level_start(level: u32) -> u32 { return (1024u - (1024u >> (2 * level))) / 3; }

//#if BLOCKS
fn joined(a: Block, b: Block) -> Block {
  let lower = b.low < a.low;
  let higher = b.high > a.high;
  let gap = (a.ends.x | b.ends.x) & GAP;
  var ends = select(a.ends, b.ends, vec4<bool>(lower.x, higher.x, lower.y, higher.y));
  ends.x = (ends.x & ~GAP) | gap;
  return Block(select(a.low, b.low, lower), select(a.high, b.high, higher), ends);
}

@compute @workgroup_size(256) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  let start = POINTS * group.x + 16 * local;
  let own = BLOCKS_EACH * group.x;
  var block = Block(vec2f(1e38), vec2f(-1e38), vec4u(0));
  for (var i = start; i < min(start + 16, position_count()); i++) {
    let p = position_at(i);
    if (is_point(p)) { block = joined(block, Block(p.xy, p.xy, vec4u(i))); } else { block.ends.x |= GAP; }
  }
  blocks[own + local] = block;
  var count = 256u;
  var first = own;
  while (count > 1) {
    storageBarrier();
    let next = first + count;
    count = count / 4;
    if (local < count) {
      let from_block = first + 4 * local;
      blocks[next + local] = joined(joined(blocks[from_block], blocks[from_block + 1]), joined(blocks[from_block + 2], blocks[from_block + 3]));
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
    let block = blocks[own + level_start(u32(level)) + (place >> (2 * u32(level)))];
    let size = 16u << (2 * u32(level));
    let first = (16 * leaf) & ~(size - 1);
    let ends = bit_of(first, start) | bit_of(min(first + size - 1, last_point), start);
    // The line between two points of a block stays inside its box.
    if (any(block.low > shown.high) || any(block.high < shown.low)) { return ends; }
    let gap = (block.ends.x & GAP) != 0;
    let narrow = (block.high - block.low) * shown.scale < vec2f(NARROW);
    if (!gap && narrow.x) { return ends | bit_of(block.ends.z, start) | bit_of(block.ends.w, start); }
    if (!gap && narrow.y) { return ends | bit_of(block.ends.x, start) | bit_of(block.ends.y, start); }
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
