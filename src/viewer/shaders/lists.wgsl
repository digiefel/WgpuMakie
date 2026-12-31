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
// For a line, thinning.wgsl keeps either all points of a leaf of 16 or at most four. The two counts
// are then all points kept and those to list individually. Full leaves need only their starting point.
// The last leaf can be shorter. If it has four points or fewer, we just list them.
//
// One shader does all three. The number of rows of workgroups tells it the step, and only the first row works.
const COUNT = 1u;
const ADD = 2u;
const WRITE = 3u;

// 32 words per group for the visible bits, another 32 for the missing bits (except lines), then two sums per group.
@group(0) @binding(0) var<storage, read_write> bits: array<u32>;
@group(0) @binding(1) var<storage, read_write> visible: array<u32>;
@group(0) @binding(2) var<storage, read_write> missing: array<u32>;
// The arguments of the draw command for each list, five numbers each. The second one is the number of pieces.
@group(0) @binding(3) var<storage, read_write> draws: array<u32, 10>;

fn sums_at(group: u32) -> u32 { return arrayLength(&bits) - 2 * (group_count() - group); }
//#if THINNED
fn group_count() -> u32 { return arrayLength(&bits) / 34; }
fn leaf_count() -> u32 { return (arrayLength(&visible) - 4) / 6; }
fn counts(word: u32) -> vec2u {
  let n = countOneBits(vec2u(bits[word] & 65535u, bits[word] >> 16));
  let listed = select(n, vec2u(0), n > vec2u(4));
  return vec2u(n.x + n.y, listed.x + listed.y);
}
//#else
fn group_count() -> u32 { return arrayLength(&bits) / 66; }
fn bits_of(word: u32) -> vec2u { return vec2u(bits[word], bits[32 * group_count() + word]); }
fn counts(word: u32) -> vec2u { return countOneBits(bits_of(word)); }
//#end

@compute @workgroup_size(32) fn main(@builtin(workgroup_id) id: vec3u, @builtin(local_invocation_index) local: u32, @builtin(num_workgroups) workgroups: vec3u) {
  if (id.y > 0) { return; }
  switch (workgroups.y) {
    case COUNT: { count_bits(32 * id.x + local); }
    case ADD: { if (local == 0) { add_counts(); } }
    default: { write_pieces(id.x, local); }
  }
}

fn count_bits(group: u32) {
  if (group >= group_count()) { return; }
  var sum = vec2u(0);
  for (var word = 32 * group; word < 32 * group + 32; word++) { sum += counts(word); }
  bits[sums_at(group)] = sum.x;
  bits[sums_at(group) + 1] = sum.y;
}

fn add_counts() {
  var sum = vec2u(0);
  for (var group = 0u; group < group_count(); group++) {
    let at = sums_at(group);
    let own = vec2u(bits[at], bits[at + 1]);
    bits[at] = sum.x;
    bits[at + 1] = sum.y;
    sum += own;
  }
  visible[0] = sum.x;
  draws[1] = sum.x;
  //#if THINNED
  // Header: retained count, index base, empty preceding page, original count. Without full leaves
  // the indices begin right after the header. Page zero has no full leaf coming from the left.
  visible[1] = select(4 + 2 * leaf_count(), 4u, sum.x == sum.y);
  visible[2] = 0u;
  //#else
  missing[0] = sum.y;
  draws[6] = sum.y;
  //#end
}

//#if THINNED
// Each page describes 16 successive *output* points. The first word gives the original
// leaf's end (exclusive) and the position in this page where it starts, or zero.
// The leaf covering the first point of the page writes the second word, the offset
// into the packed indices after accounting for all full leaves starting before this page.
fn write_leaf(first: u32, mask: u32, at: vec2u) -> vec2u {
  let n = countOneBits(mask);
  if (n == 0) { return at; }
  let indices = visible[1];
  let page = 4 + 2 * (at.x >> 4);
  let start = at.x & 15u;
  if (n > 4) {
    visible[page] = first + 16 + start;
    if (start == 0) { visible[page + 1] = at.y; }
    else if (start + n > 16) { visible[page + 3] = at.y - start; }
    return at + vec2u(n, 0);
  }
  if (indices != 4u) {
    // The last output on a page owns the range entry. A sparse last point
    // means no full leaf started here. Clear any entry from the previous view.
    if (start + n >= 16 || at.x + n == visible[0]) { visible[page] = 0u; }
    if (start + n > 16 && at.x + n == visible[0]) { visible[page + 2] = 0u; }
    if (start == 0) { visible[page + 1] = at.y; }
    else if (start + n > 16) { visible[page + 3] = at.y + 16 - start; }
  }
  var next = indices + at.y;
  for (var rest = mask; rest != 0; rest &= rest - 1) {
    visible[next] = first + firstTrailingBit(rest);
    next++;
  }
  return at + vec2u(n);
}
//#end

fn write_pieces(group: u32, local: u32) {
  //#if THINNED
  // All points survived. The vertex shader will use the original positions directly.
  if (visible[0] == visible[3]) { return; }
  //#end
  let word = 32 * group + local;
  var at = vec2u(bits[sums_at(group)], bits[sums_at(group) + 1]);
  for (var before = 32 * group; before < word; before++) { at += counts(before); }
  //#if THINNED
  at = write_leaf(32 * word, bits[word] & 65535u, at);
  _ = write_leaf(32 * word + 16, bits[word] >> 16, at);
  //#else
  at += vec2u(1);
  let own = bits_of(word);
  for (var rest = own.x; rest != 0; rest &= rest - 1) {
    visible[at.x] = 32 * word + firstTrailingBit(rest);
    at.x++;
  }
  for (var rest = own.y; rest != 0; rest &= rest - 1) {
    missing[at.y] = 32 * word + firstTrailingBit(rest);
    at.y++;
  }
  //#end
}
