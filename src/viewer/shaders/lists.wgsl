// Turn visibility/thinning bits into compacted piece/point lists via COUNT (1), ADD (2), WRITE (3).
// `draws` has five numbers to draw the visible pieces, five to draw the missing ones, and how many groups of pieces there are, as in `large.jl`.
const COUNT = 1u;
const ADD = 2u;
const WRITE = 3u;
const DRAW_GROUPS = 10u;

@group(0) @binding(0) var<storage, read_write> bits: array<u32>;
@group(0) @binding(1) var<storage, read_write> visible: array<u32>;
@group(0) @binding(2) var<storage, read_write> missing: array<u32>;
@group(0) @binding(3) var<storage, read_write> draws: array<u32>;

fn stride_groups() -> u32 { return arrayLength(&bits) / 66; }
fn bits_of(word: u32) -> vec2u {
  let half = 32 * stride_groups();
  return vec2u(bits[word], bits[half + word]);
}
fn sums_at(group: u32) -> u32 { return 64 * stride_groups() + 2 * group; }
fn active_groups() -> u32 { return draws[DRAW_GROUPS]; }

var<workgroup> shares: array<vec2u, 32>;

@compute @workgroup_size(32) fn main(@builtin(workgroup_id) id: vec3u, @builtin(local_invocation_index) local: u32, @builtin(num_workgroups) workgroups: vec3u) {
  if (id.y > 0) { return; }
  if (workgroups.y == COUNT) { count_bits(id.x, local); }
  else if (workgroups.y == ADD) { add_counts(local); }
  else { write_pieces(id.x, local); }
}

fn count_bits(group: u32, local: u32) {
  shares[local] = countOneBits(bits_of(32 * group + local));
  workgroupBarrier();
  if (local == 0) {
    var sum = vec2u(0);
    for (var i = 0u; i < 32; i++) { sum += shares[i]; }
    bits[sums_at(group)] = sum.x;
    bits[sums_at(group) + 1] = sum.y;
  }
}

fn add_counts(local: u32) {
  let active = active_groups();
  let each = (active + 31) / 32;
  let end = min(each * (local + 1), active);
  var sum = vec2u(0);
  for (var idx = each * local; idx < end; idx++) {
    let at = sums_at(idx);
    sum += vec2u(bits[at], bits[at + 1]);
  }
  shares[local] = sum;
  workgroupBarrier();
  sum = vec2u(0);
  for (var i = 0u; i < local; i++) { sum += shares[i]; }
  for (var idx = each * local; idx < end; idx++) {
    let at = sums_at(idx);
    let own = vec2u(bits[at], bits[at + 1]);
    bits[at] = sum.x;
    bits[at + 1] = sum.y;
    sum += own;
  }
  if (local == 31) {
    visible[0] = sum.x;
    missing[0] = sum.y;
    draws[1] = sum.x;
    draws[6] = sum.y;
  }
}

fn write_pieces(group: u32, local: u32) {
  if (group >= active_groups()) { return; }
  let word = 32 * group + local;
  var at = 1 + vec2u(bits[sums_at(group)], bits[sums_at(group) + 1]);
  for (var before = 32 * group; before < word; before++) { at += countOneBits(bits_of(before)); }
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
