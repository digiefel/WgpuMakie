// Turn the bits for the pieces of a large plot into two lists for the graphics card: the pieces that are visible, and those that are
// missing (`hidden.wgsl`). A list has the number of pieces and then the pieces, in the order of the plot, because of two at the same depth
// the later one is on top. A large line uses the first list for its points (`thinning.wgsl`).
//
// Three steps follow each other, because the graphics card works on many pieces at once. For *groups* of 1024 pieces each:
//
//     COUNT     count the bits of each group                    sums:    3  0  5
//     ADD       add up the counts before each group             places:  0  3  3     the list has 8 pieces
//     WRITE     each group writes its pieces from its place on
//
// A large line needs few of its points for a frame, so its list has room for `MOST_LISTED` of them. If the frame needs more, `lines.wgsl` finds the others by the
// bits, which follow in the same buffer: the place of the first piece of each group, and then the bits of all groups.
//
// To add up, each of 32 invocations takes a run of groups that follow each other, and then the sums of all runs before its own.
//
// One shader does all three. The number of rows of workgroups tells it the step, and only the first row works.
const COUNT = 1u;
const ADD = 2u;
const WRITE = 3u;
const MOST_LISTED = 1048576u;

// 32 words for the bits of each group that are visible, then as many for those that are missing, then two sums for each group.
@group(0) @binding(0) var<storage, read_write> bits: array<u32>;
@group(0) @binding(1) var<storage, read_write> visible: array<u32>;
@group(0) @binding(2) var<storage, read_write> missing: array<u32>;
// The arguments of the draw command for each list, five numbers each. The second one is the number of pieces.
@group(0) @binding(3) var<storage, read_write> draws: array<u32, 10>;

fn group_count() -> u32 { return arrayLength(&bits) / 66; }
fn bits_of(word: u32) -> vec2u { return vec2u(bits[word], bits[32 * group_count() + word]); }
fn sums_at(group: u32) -> u32 { return 64 * group_count() + 2 * group; }
fn is_short() -> bool { return arrayLength(&visible) <= 1024 * (group_count() - 1); }

@compute @workgroup_size(32) fn main(@builtin(workgroup_id) id: vec3u, @builtin(local_invocation_index) local: u32, @builtin(num_workgroups) workgroups: vec3u) {
  if (id.y > 0) { return; }
  // With a `switch` around the barrier of `add_counts`, or a `return` after it, Windows' own graphics driver (WARP) crashed.
  if (workgroups.y == COUNT) { count_bits(32 * id.x + local); }
  else if (workgroups.y == ADD) { add_counts(local); }
  else { write_pieces(id.x, local); }
}

fn count_bits(group: u32) {
  if (group >= group_count()) { return; }
  var sum = vec2u(0);
  for (var word = 32 * group; word < 32 * group + 32; word++) { sum += countOneBits(bits_of(word)); }
  bits[sums_at(group)] = sum.x;
  bits[sums_at(group) + 1] = sum.y;
}

var<workgroup> runs: array<vec2u, 32>;
fn add_counts(local: u32) {
  let each = (group_count() + 31) / 32;
  let end = min(each * (local + 1), group_count());
  var sum = vec2u(0);
  for (var group = each * local; group < end; group++) {
    let at = sums_at(group);
    let own = vec2u(bits[at], bits[at + 1]);
    bits[at] = sum.x;
    bits[at + 1] = sum.y;
    sum += own;
  }
  runs[local] = sum;
  workgroupBarrier();
  var before = vec2u(0);
  for (var i = 0u; i < local; i++) { before += runs[i]; }
  for (var group = each * local; group < end; group++) {
    bits[sums_at(group)] += before.x;
    bits[sums_at(group) + 1] += before.y;
    if (is_short()) { visible[1 + MOST_LISTED + group] = bits[sums_at(group)]; }
  }
  if (local < 31) { return; }
  {
    let all = before + sum;
    visible[0] = all.x;
    missing[0] = all.y;
    draws[1] = all.x;
    draws[6] = all.y;
  }
}

fn write_pieces(group: u32, local: u32) {
  let word = 32 * group + local;
  var at = 1 + vec2u(bits[sums_at(group)], bits[sums_at(group) + 1]);
  for (var before = 32 * group; before < word; before++) { at += countOneBits(bits_of(before)); }
  let own = bits_of(word);
  let most = select(arrayLength(&visible), MOST_LISTED + 1, is_short());
  if (is_short()) { visible[1 + MOST_LISTED + group_count() + word] = own.x; }
  for (var rest = own.x; rest != 0 && at.x < most; rest &= rest - 1) {
    visible[at.x] = 32 * word + firstTrailingBit(rest);
    at.x++;
  }
  for (var rest = own.y; rest != 0; rest &= rest - 1) {
    missing[at.y] = 32 * word + firstTrailingBit(rest);
    at.y++;
  }
}
