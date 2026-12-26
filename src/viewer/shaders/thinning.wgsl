// Choose the segments to draw of a large line. A screen has only a few thousand pixels from one side to the other, so most segments of such a
// line lie under others.
//
// The line is cut into *blocks* of 16 points in a row, and four blocks make a larger one, up to 4096 points. In a block that is narrower than
// half a pixel, from left to right or from the bottom to the top, all segments lie on top of each other, and the last one is the topmost.
// The segments after a point cover everything between their lowest and their highest end, because they are joined. So the segment that begins
// at the point shows only if this point is lower or higher than all points after it in the block:
//
//         4             points 1 to 6 of a block, drawn beside each other. From the last to the first:
//        ╱ ╲   6        6 begins the segment to the next block, so it is drawn
//     2 ╱   ╲ ╱         5 is lower than 6, so its segment is drawn
//    ╱ 3     5          4 is higher than 5 and 6, so its segment is drawn
//   1                   3 and 2 lie between 5 and 4, so their segments are hidden
//                       1 is lower than all after it, so its segment is drawn
//
// Of a block of random points, about twice the logarithm of their number are drawn: 14 segments of 1024. Many points on a smooth curve would
// all be drawn, although several lie in one pixel. So the ends are compared in steps of half a pixel.
//
// Any other block is cut into its smaller ones, and of the smallest, all segments are drawn.
//
// The blocks stay as long as the points do (`BLOCKS`). The choice is new for each zoom or pan (`CHOOSES`).

struct Block {
  // The box around the points, without those that are missing.
  low: vec2f,
  high: vec2f,
  // Is 1 if a point of the block is missing, which cuts the line, or has no color, so that it hides nothing.
  gap: u32,
}
// Of 4096 points: 256 blocks of 16, then 64 of 64, 16 of 256, 4 of 1024 and one of all.
const POINTS = 4096u;
const BLOCKS_EACH = 341u;
// Where the blocks of 16 * 4^level points begin.
fn level_start(level: u32) -> u32 { return (1024u - (1024u >> (2 * level))) / 3; }

//#if BLOCKS
fn joined(a: Block, b: Block) -> Block {
  return Block(min(a.low, b.low), max(a.high, b.high), a.gap | b.gap);
}

@compute @workgroup_size(256) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  let start = POINTS * group.x + 16 * local;
  let own = BLOCKS_EACH * group.x;
  var block = Block(vec2f(1e38), vec2f(-1e38), 0);
  for (var i = start; i < min(start + 16, position_count()); i++) {
    let p = position_at(i);
    if (is_point(p)) { block = joined(block, Block(p.xy, p.xy, 0)); } else { block.gap = 1; }
    //#if COLORS
    if (shows_nothing(color_at(i))) { block.gap = 1; }
    //#end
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
// The part of the line that shows, with room for the width of the line, and the pixels of a unit of the data. `large.jl` draws the whole line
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

// The bits of the segments that show in the smallest block `leaf`, which is a part of the narrow block of 16 * 4^level points. The segments
// go along x if `axis` is 0, and along y if it is 1.
fn on_top(leaf: u32, start: u32, level: u32, axis: u32, shown: Shown) -> u32 {
  let own = BLOCKS_EACH * (leaf / 256);
  // The ends of all points of the narrow block after the point `i`. First come the blocks after this one.
  var low = 1e38;
  var high = -1e38;
  for (var k = 0u; k < level; k++) {
    let place = (leaf % 256) >> (2 * k);
    for (var next = place + 1; (next & 3) != 0; next++) {
      let block = blocks[own + level_start(k) + next];
      low = min(low, block.low[axis]);
      high = max(high, block.high[axis]);
    }
  }
  let steps = shown.scale[axis] / NARROW;
  low = floor((low - shown.low[axis]) * steps);
  high = floor((high - shown.low[axis]) * steps);
  var found = 0u;
  for (var i = min(16 * leaf + 16, position_count()); i > 16 * leaf; i--) {
    let place = floor((position_at(i - 1)[axis] - shown.low[axis]) * steps);
    found |= select(0u, bit_of(i - 1, start), place < low || place > high);
    low = min(low, place);
    high = max(high, place);
  }
  return found;
}

// The bits of the segments that begin at the 16 points in the smallest block `leaf`, for the word of 32 points that begins at `start`.
fn chosen(leaf: u32, start: u32, shown: Shown) -> u32 {
  let own = BLOCKS_EACH * (leaf / 256);
  let place = leaf % 256;
  for (var level = 4i; level >= 0; level--) {
    let block = blocks[own + level_start(u32(level)) + (place >> (2 * u32(level)))];
    // The segments of a block stay inside its box, except the one from its last point to the next block.
    if (any(block.low > shown.high) || any(block.high < shown.low)) { return bit_of((16 * leaf) | ((16u << (2 * u32(level))) - 1), start); }
    let narrow = (block.high - block.low) * shown.scale < vec2f(NARROW);
    if (block.gap == 0 && any(narrow)) { return on_top(leaf, start, u32(level), select(1u, 0u, narrow.y), shown); }
  }
  // All segments of the block.
  let points = min(16u, position_count() - 16 * leaf);
  return ((1u << points) - 1) << (16 * leaf - start);
}

@compute @workgroup_size(32) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  let word = 32 * group.x + local;
  let start = 32 * word;
  let shown = shown_part();
  var chosen_segments = 0u;
  if (start < position_count()) { chosen_segments = chosen(2 * word, start, shown); }
  if (start + 16 < position_count()) { chosen_segments |= chosen(2 * word + 1, start, shown); }
  bits[word] = chosen_segments;
}
//#end
