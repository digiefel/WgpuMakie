// Choose the points to draw of a line. A screen has only a few thousand pixels from one side to the other, so most points of a long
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
// A figure can have a thousand lines, and each start of a computation takes time. So all lines share their buffers, and one computation chooses the points
// of all of them. Each line has a row of *slots*, one for each of its points and at least 32 more. The blocks are cut from the slots:
//
//     slots       0            1024         2048                      6144
//     lines       │ line 1     │ line 2     │ line 3                  │
//     blocks      │ 16 slots each: every one belongs to a single line │
//                 │ 4096 slots: three lines  │ 4096: line 3 and none  │     a block that several lines share is always cut
//
// The blocks stay as long as the points do (`BLOCKS`). The choice is new for each zoom or pan (`CHOOSES`).

// A block in the buffer.
struct Block {
  // The left and lower side of the box around its points.
  low: vec2f,
  // Its width and height, each in the upper 16 bits of a decimal number, rounded up. `GAP` is the sign of the height.
  size: u32,
  // Which of its smallest blocks has the point at the left, the right, the lower and the upper end, 8 bits for each. A smallest block has the points themselves.
  ends: u32,
}
// A point of the block is missing, which cuts the line.
const GAP = 0x80000000u;
struct Box {
  // The box around the points, without those that are missing.
  low: vec2f,
  high: vec2f,
  ends: vec4u,
  has_gap: bool,
}
// The box around no points.
const NO_POINTS = Box(vec2f(1e38), vec2f(-1e38), vec4u(0), false);
fn box_of(block: Block) -> Box {
  let size = bitcast<vec2f>(vec2u(block.size << 16, block.size) & vec2u(0x7fff0000));
  let high = select(block.low + size, NO_POINTS.high, block.low.x == NO_POINTS.low.x);
  return Box(block.low, high, (vec4u(block.ends) >> vec4u(0, 8, 16, 24)) & vec4u(255), (block.size & GAP) != 0);
}
// Of 4096 slots: 256 blocks of 16, then 64 of 64, 16 of 256, 4 of 1024 and one of all.
const SLOTS = 4096u;
const BLOCKS_EACH = 341u;
// Where the blocks of 16 * 4^level slots begin.
fn level_start(level: u32) -> u32 { return (1024u - (1024u >> (2 * level))) / 3; }
// The place of the block of this level that has the slots from 16 * `leaf` on.
fn block_at(leaf: u32, level: u32) -> u32 { return BLOCKS_EACH * (leaf / 256) + level_start(level) + ((leaf % 256) >> (2 * level)); }

//#if BLOCKS
fn joined(a: Box, b: Box) -> Box {
  let lower = b.low < a.low;
  let higher = b.high > a.high;
  let ends = select(a.ends, b.ends, vec4<bool>(lower.x, higher.x, lower.y, higher.y));
  return Box(select(a.low, b.low, lower), select(a.high, b.high, higher), ends, a.has_gap || b.has_gap);
}
fn block_of(box: Box) -> Block {
  let size = min((bitcast<vec2u>(max(box.high - box.low, vec2f(0))) + 0xffff) >> vec2u(16), vec2u(0x7f7f));
  return Block(box.low, size.x | (size.y << 16) | select(0u, GAP, box.has_gap), box.ends.x | (box.ends.y << 8) | (box.ends.z << 16) | (box.ends.w << 24));
}
// The first slot of the line, and the one after its last.
fn own_slots() -> vec2u { return 64 * vec2u(u32(plot.slots.x), u32(plot.slots.x + plot.slots.y)); }
fn is_within(first: u32, size: u32) -> bool { return first >= own_slots().x && first + size <= own_slots().y; }

@compute @workgroup_size(256) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  let start = own_slots().x;
  let from_slot = SLOTS * (start / SLOTS + group.x);
  var box = NO_POINTS;
  if (is_within(from_slot + 16 * local, 16)) {
    let first = from_slot + 16 * local - start;
    for (var i = first; i < min(first + 16, position_count()); i++) {
      let p = position_at(i);
      if (is_point(p)) { box = joined(box, Box(p.xy, p.xy, vec4u(i - first), false)); } else { box.has_gap = true; }
    }
    blocks[block_at(from_slot / 16 + local, 0)] = block_of(box);
  }
  for (var level = 1u; level < 5; level++) {
    storageBarrier();
    let leaves = 1u << (2 * level);
    let first = from_slot + 16 * leaves * local;
    if (local < 256 / leaves && first < own_slots().y && first + 16 * leaves > start) {
      // A block that other lines share has a gap and is as large as can be.
      box = Box(vec2f(-1e38), vec2f(1e38), vec4u(0), true);
      if (is_within(first, 16 * leaves)) {
        box = NO_POINTS;
        for (var k = 0u; k < 4; k++) {
          var part = box_of(blocks[block_at(first / 16 + k * leaves / 4, level - 1)]);
          part.ends = k * leaves / 4 + select(part.ends, vec4u(0), level == 1);
          box = joined(box, part);
        }
      }
      blocks[block_at(first / 16, level)] = block_of(box);
    }
  }
}
//#end

//#if CHOOSES
// Three steps follow each other. Each works on *groups* of 1024 slots:
//
//     CHOOSE    choose the points, a bit for each slot, and count them    slots 0 to 1023: 9     1024 to 2047: 5     2048 to 3071: 4
//     ADD       add up the counts of the groups before in the same line                    0                   9                   0     line 2 begins at 2048
//     WRITE     each group writes the points of its slots from there on
//
// The list of the chosen points has an *entry* for every 32 slots with at least one chosen point, so it takes an eighth of the room that the number
// of each point would. An index says in which entry the points 0, 32, 64, ... are. If the points 5, 9, 40 and 41 are chosen:
//
//     index      0
//     entries    first slot 0,  bits of 5 and 9,  0 chosen before    │    first slot 32,  bits of 8 and 9,  2 chosen before
//
// One shader does all three, and the number of rows of workgroups tells it the step.
const CHOOSE = 1u;
const ADD = 2u;

struct Line {
  // Its first slot, its number of points, and the corners of a segment.
  start: u32,
  count: u32,
  corners: u32,
  // Whether the line or its scene changed since the last frame. Otherwise the choice stays.
  has_changed: u32,
  // The part of the line that shows, with room for its width, in the units of the data, and the pixels of such a unit.
  low: vec2f,
  high: vec2f,
  scale: vec2f,
  // The number of its slots.
  slots: u32,
}
@group(0) @binding(0) var<storage, read> lines: array<Line>;
@group(0) @binding(1) var<storage, read> blocks: array<Block>;
// 32 words of bits for each group, then two sums for each: its chosen points, and its words with any.
@group(0) @binding(2) var<storage, read_write> bits: array<u32>;
// 8 words for every 64 slots. Each line has its index there, with the number of its chosen points as the last word, and then its entries.
@group(0) @binding(3) var<storage, read_write> list: array<u32>;
// The arguments of the draw command of each line.
@group(0) @binding(4) var<storage, read_write> draws: array<vec4u>;

fn group_count() -> u32 { return arrayLength(&bits) / 34; }
fn sums_at(group: u32) -> vec2u { return vec2u(bits[32 * group_count() + 2 * group], bits[32 * group_count() + 2 * group + 1]); }
fn save_sums(group: u32, sums: vec2u) {
  bits[32 * group_count() + 2 * group] = sums.x;
  bits[32 * group_count() + 2 * group + 1] = sums.y;
}
// How many points a word has, and whether it has any.
fn count_of(word: u32) -> vec2u { return vec2u(countOneBits(word), u32(word != 0)); }

// The line that has this slot. The slots after the last line count as its own.
fn line_at(slot: u32) -> u32 {
  var first = 0u;
  var end = arrayLength(&lines);
  while (end - first > 1) {
    let middle = (first + end) / 2;
    if (lines[middle].start <= slot) { first = middle; } else { end = middle; }
  }
  return first;
}

const NARROW = 0.5;
// The bit of `slot` in the word for the 32 slots from `start` on, if it is one of them.
fn bit_of(slot: u32, start: u32) -> u32 { return select(0u, 1u << (slot - start), slot >= start && slot < start + 32); }

// The bits of the 16 slots from 16 * `leaf` on, in the word for the 32 slots that begins at `start`.
fn chosen(leaf: u32, start: u32, line: Line) -> u32 {
  let last_slot = line.start + line.count - 1;
  if (16 * leaf > last_slot) { return 0; }
  let own = box_of(blocks[block_at(leaf, 0)]);
  for (var level = 4i; level >= 0; level--) {
    let box = box_of(blocks[block_at(leaf, u32(level))]);
    let leaves = 1u << (2 * u32(level));
    let first = 16 * (leaf & ~(leaves - 1));
    let sides = bit_of(first, start) | bit_of(min(first + 16 * leaves - 1, last_slot), start);
    // The line between two points of a block stays inside its box.
    if (any(box.low > line.high) || any(box.high < line.low)) { return sides; }
    let narrow = (box.high - box.low) * line.scale < vec2f(NARROW);
    if (box.has_gap || !any(narrow)) { continue; }
    // The two points at its ends in the other direction, if they are among these 16.
    let points = 16 * leaf + select(own.ends.xy, own.ends.zw, narrow.x);
    let is_here = select(box.ends.xy, box.ends.zw, narrow.x) == vec2u(leaf % leaves);
    return sides | select(0u, bit_of(points.x, start), level == 0 || is_here.x) | select(0u, bit_of(points.y, start), level == 0 || is_here.y);
  }
  // All points of the block.
  return ((1u << min(16u, last_slot + 1 - 16 * leaf)) - 1) << (16 * leaf - start);
}

// How many points each word of the group has, and whether it has any. The highest bit says that a line begins there, or somewhere in the group in
// case of its sums.
var<workgroup> counts: array<vec2u, 32>;
const BEGINS = 0x80000000u;

@compute @workgroup_size(32) fn main(@builtin(workgroup_id) id: vec3u, @builtin(local_invocation_index) local: u32, @builtin(num_workgroups) workgroups: vec3u) {
  if (id.y > 0) { return; }
  let word = 32 * id.x + local;
  if (workgroups.y == CHOOSE) {
    let line = lines[line_at(32 * word)];
    if (line.has_changed > 0) { bits[word] = chosen(2 * word, 32 * word, line) | chosen(2 * word + 1, 32 * word, line); }
    counts[local] = count_of(bits[word]) | vec2u(select(0u, BEGINS, line.start == 32 * word), 0);
    workgroupBarrier();
    if (local == 0) {
      var sums = vec2u(0);
      for (var k = 0u; k < 32; k++) { sums = select(sums + counts[k], counts[k], counts[k].x >= BEGINS); }
      save_sums(id.x, sums);
    }
  } else if (workgroups.y == ADD) {
    if (local > 0) { return; }
    var before = vec2u(0);
    for (var group = 0u; group < group_count(); group++) {
      let own = sums_at(group);
      save_sums(group, before);
      before = select(before + own, own & vec2u(~BEGINS, ~0u), own.x >= BEGINS);
    }
  } else {
    write_points(id.x, word);
  }
}

fn write_points(group: u32, word: u32) {
  let number = line_at(32 * word);
  let line = lines[number];
  if (line.has_changed == 0 || 32 * word >= line.start + line.slots) { return; }
  // How many points of the line are chosen before this word, and how many entries there are.
  var before = select(sums_at(group), vec2u(0), line.start >= 1024 * group);
  for (var k = max(32 * group, line.start / 32); k < word; k++) { before += count_of(bits[k]); }
  let index = line.start / 8;
  let entries = index + line.slots / 32;
  let own = bits[word];
  if (own != 0) {
    let at = entries + 3 * before.y;
    list[at] = 32 * word - line.start;
    list[at + 1] = own;
    list[at + 2] = before.x;
    let next = (before.x + 31) / 32;
    if (32 * next < before.x + countOneBits(own)) { list[index + next] = before.y; }
  }
  // The last word knows how many there are.
  if (32 * word + 32 == line.start + line.slots) {
    let count = before.x + countOneBits(own);
    list[entries - 1] = count;
    draws[number] = vec4u(line.corners, max(count, 1) - 1, 0, 0);
  }
}
//#end
