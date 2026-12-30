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
// The blocks stay as long as the points do. `choose_copies!` in `large.jl` chooses which of them are drawn, for each zoom or pan.

// A block in the buffer. The box around ten million points would take much memory, so there are only the numbers of the points at its ends, counted from the start of
// the 4096 points: the left and the right one, and the lower and the upper one, each in 12 bits.
struct Block { x: u32, y: u32 }
// The highest bit of `x` says that a point of the block is missing, which cuts the line, and the next one that all are.
const GAP = 0x80000000u;
const EMPTY = 0x40000000u;
struct Box {
  // The box around the points, without those that are missing.
  low: vec2f,
  high: vec2f,
  // The numbers of the points at the left, the right, the lower and the upper end.
  ends: vec4u,
  has_gap: bool,
}
// `block` is one of the 4096 points from `start` on.
fn box_of(block: Block, start: u32) -> Box {
  let has_gap = (block.x & GAP) != 0;
  let ends = start + vec4u(block.x & 4095, (block.x >> 12) & 4095, block.y & 4095, block.y >> 12);
  if ((block.x & EMPTY) != 0) { return Box(vec2f(1e38), vec2f(-1e38), ends, has_gap); }
  return Box(vec2f(position_at(ends.x).x, position_at(ends.z).y), vec2f(position_at(ends.y).x, position_at(ends.w).y), ends, has_gap);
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
  return Box(select(a.low, b.low, lower), select(a.high, b.high, higher), ends, a.has_gap || b.has_gap);
}
fn block_of(box: Box) -> Block {
  let ends = box.ends & vec4u(4095);
  return Block(ends.x | (ends.y << 12) | select(0u, GAP, box.has_gap) | select(0u, EMPTY, box.low.x > box.high.x), ends.z | (ends.w << 12));
}

@compute @workgroup_size(256) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  let start = POINTS * group.x;
  let own = BLOCKS_EACH * group.x;
  var box = Box(vec2f(1e38), vec2f(-1e38), vec4u(0), false);
  for (var i = start + 16 * local; i < min(start + 16 * local + 16, position_count()); i++) {
    let p = position_at(i);
    if (is_point(p)) { box = joined(box, Box(p.xy, p.xy, vec4u(i), false)); } else { box.has_gap = true; }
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
