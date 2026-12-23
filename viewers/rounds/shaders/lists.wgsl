// Turn the bits for the pieces of a large plot into two lists for the graphics card: the pieces that are visible, and those that are
// missing (`hidden.wgsl`). A list has the number of pieces and then the pieces, in the order of the plot, because of two at the same depth
// the later one is on top. A large line uses the first list for its points (`thinning.wgsl`).
//
// Three computations follow each other, because the graphics card works on many pieces at once. For *groups* of 1024 pieces each:
//
//     FIRST     count the bits of each group                    sums:    3  0  5
//     SECOND    add up the counts before each group             places:  0  3  3     the list has 8 pieces
//     THIRD     each group writes its pieces from its place on

// 32 words for the bits of each group that are visible, then as many for those that are missing, then two sums for each group.
@group(0) @binding(0) var<storage, read_write> bits: array<u32>;
@group(0) @binding(1) var<storage, read_write> visible: array<u32>;
@group(0) @binding(2) var<storage, read_write> missing: array<u32>;
// The arguments of the draw command for each list, five numbers each. The second one is the number of pieces.
@group(0) @binding(3) var<storage, read_write> draws: array<u32, 10>;

fn group_count() -> u32 { return arrayLength(&bits) / 98; }
fn bits_of(word: u32) -> vec2u { return vec2u(bits[word], bits[32 * group_count() + word]); }
fn sums_at(group: u32) -> u32 { return 96 * group_count() + 2 * group; }

//#if FIRST
@compute @workgroup_size(64) fn main(@builtin(global_invocation_id) id: vec3u) {
  if (id.x >= group_count()) { return; }
  var sum = vec2u(0);
  for (var word = 32 * id.x; word < 32 * id.x + 32; word++) { sum += countOneBits(bits_of(word)); }
  bits[sums_at(id.x)] = sum.x;
  bits[sums_at(id.x) + 1] = sum.y;
}
//#end

//#if SECOND
@compute @workgroup_size(1) fn main() {
  var sum = vec2u(0);
  for (var group = 0u; group < group_count(); group++) {
    let at = sums_at(group);
    let own = vec2u(bits[at], bits[at + 1]);
    bits[at] = sum.x;
    bits[at + 1] = sum.y;
    sum += own;
  }
  // The next test is the other one of the two rounds.
  bits[arrayLength(&bits) - 1] ^= 1;
  visible[0] = sum.x;
  missing[0] = sum.y;
  draws[1] = sum.x;
  draws[6] = sum.y;
}
//#end

//#if THIRD
@compute @workgroup_size(32) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  let word = 32 * group.x + local;
  var at = 1 + vec2u(bits[sums_at(group.x)], bits[sums_at(group.x) + 1]);
  for (var before = 32 * group.x; before < word; before++) { at += countOneBits(bits_of(before)); }
  let own = bits_of(word);
  for (var rest = own.x; rest != 0; rest &= rest - 1) {
    visible[at.x] = 32 * word + firstTrailingBit(rest);
    at.x++;
  }
  for (var rest = own.y; rest != 0; rest &= rest - 1) {
    missing[at.y] = 32 * word + firstTrailingBit(rest);
    at.y++;
  }
}
//#end
