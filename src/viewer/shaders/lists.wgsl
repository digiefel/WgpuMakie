// Turn the bits for the pieces of a large plot into two lists for the graphics card: the pieces that are visible, and those that
// missing (`hidden.wgsl`). A list has the number of pieces and then the pieces, in the order of the plot, because of two at the same depth
// the later one is on top. A large line uses the first list for its points (`thinning.wgsl`).
//
// Three steps follow each other, because the graphics card works on many pieces at once. For *groups* of 1024 pieces each:
//
//     COUNT     count the bits of each group                    sums:    3  0  5
//     ADD       add up the counts before each group             places:  0  3  3     the list has 8 pieces
//     WRITE     each group writes its pieces from its place on
//
// One shader does all three. The number of rows of workgroups tells it the step, and only the first row works.
//
// For dense-capable lines (`THINNED`):
//   Pass 1 (without `SECOND`):
//     Case A (total <= MOST_LISTED): writes ALL thinned point indices to `visible[1..total]`; sets Wave 0 = min(segs, WAVE0_MAX)
//       and rem = segs - Wave 0 (`draws[21]`). Writes `(rem_groups, 1, 1)` to `draws[24..26]`.
//     Case B (total > MOST_LISTED): writes newest Wave 0 + 1 raw point indices to `visible[1..w0+1]` with high-bit flag `0x80000000u`
//       and sets `rem = raw_segs - Wave 0`.
//     If `rem > 0`, enables `hiz_buf`/`near_buf`.
//   Pass 2 (`THINNED` + `SECOND`): compacts `bits` for `rem_groups` groups into `missing[1..kept]` (`wave1`, newest-first).
//     If `sum.x <= cap`, sets Slot 2 (`draws[11] = sum.x`, `draws[16] = 0`); else triggers Overflow Slot 3 (`draws[11] = 0`, `draws[16] = rem`, `draws[18] = w0`).
//
// For streaming block-culled scatter (`BLOCKS` without `THINNED`):
//   Reads visible block indices from `dispatch_buf` (read-only) so COUNT, ADD, WRITE touch only visible blocks.
const COUNT = 1u;
const ADD = 2u;
const WRITE = 3u;
//#if THINNED
const WAVE0_MIN = 65536u;
const WAVE0_MAX = 262144u;
const MOST_LISTED = 2097152u;
//#end

// 32 words for the bits of each group that are visible, then as many for those that are missing, then two sums for each group
// (plus 1 frame_id word per group for streaming `cull_scatter` when `BLOCKS` is set without `THINNED`).
@group(0) @binding(0) var<storage, read_write> bits: array<u32>;
@group(0) @binding(1) var<storage, read_write> visible: array<u32>;
@group(0) @binding(2) var<storage, read_write> missing: array<u32>;
// The arguments of the draw command(s): 10 words normally, or 28 words for dense-capable lines.
@group(0) @binding(3) var<storage, read_write> draws: array<u32>;
//#if THINNED
@group(0) @binding(4) var<storage, read_write> hiz_buf: array<u32>;
@group(0) @binding(5) var<storage, read_write> near_buf: array<u32>;
//#else
//#if BLOCKS
@group(0) @binding(4) var<storage, read> dispatch_buf: array<u32>;
//#end
//#end

fn group_count() -> u32 {
  //#if THINNED
  return arrayLength(&bits) / 66u;
  //#else
  //#if BLOCKS
  return arrayLength(&bits) / 67u;
  //#else
  return arrayLength(&bits) / 66u;
  //#end
  //#end
}
fn bits_of(word: u32) -> vec2u { return vec2u(bits[word], bits[32u * group_count() + word]); }
fn sums_at(group: u32) -> u32 { return 64u * group_count() + 2u * group; }

fn real_group_at(idx: u32) -> u32 {
  //#if THINNED
  return idx;
  //#else
  //#if BLOCKS
  return select(dispatch_buf[4u + idx], idx, (dispatch_buf[3] & 0x80000000u) != 0u);
  //#else
  return idx;
  //#end
  //#end
}
fn active_groups() -> u32 {
  //#if THINNED
  //#if SECOND
  return (draws[21] + 1023u) / 1024u;
  //#else
  return group_count();
  //#end
  //#else
  //#if BLOCKS
  return dispatch_buf[0];
  //#else
  return group_count();
  //#end
  //#end
}

//#if THINNED
//#if SECOND
var<workgroup> skip_wg: u32;
//#end
//#else
var<workgroup> skip_wg: u32;
//#end

@compute @workgroup_size(32) fn main(@builtin(workgroup_id) id: vec3u, @builtin(local_invocation_index) local: u32, @builtin(num_workgroups) workgroups: vec3u) {
  if (id.y > 0) { return; }
  //#if THINNED
  //#if SECOND
  if (local == 0u) { skip_wg = select(0u, 1u, draws[21] == 0u); }
  if (workgroupUniformLoad(&skip_wg) != 0u) { return; }
  //#end
  //#else
  if (local == 0u) {
    var skip = select(0u, 1u, (visible[0] & 0x80000000u) != 0u);
    //#if BLOCKS
    if (dispatch_buf[0] == 0u) { skip = 1u; }
    //#end
    skip_wg = skip;
  }
  if (workgroupUniformLoad(&skip_wg) != 0u) { return; }
  //#end
  // Not a `switch`: with the barrier of `add_counts` inside of one, the driver with which Windows draws on the processor (WARP) crashes.
  //#if FIRST
  count_bits(id.x, local);
  //#else
  //#if THIRD
  write_pieces(id.x, local);
  //#else
  if (workgroups.y == COUNT) { count_bits(id.x, local); }
  else if (workgroups.y == ADD) { add_counts(local); }
  else { write_pieces(id.x, local); }
  //#end
  //#end
}

var<workgroup> cshares: array<vec2u, 32>;
fn count_bits(workgroup: u32, local: u32) {
  //#if THINNED
  //#if SECOND
  if (local == 0u) { skip_wg = select(0u, 1u, workgroup >= active_groups()); }
  if (workgroupUniformLoad(&skip_wg) != 0u) { return; }
  let w = 32u * workgroup + local;
  let own = vec2u(countOneBits(bits[w]), 0u);
  cshares[local] = own;
  workgroupBarrier();
  if (local == 0u) {
    var sum = 0u;
    for (var i = 0u; i < 32u; i++) { sum += cshares[i].x; }
    bits[sums_at(workgroup)] = sum;
    bits[sums_at(workgroup) + 1u] = 0u;
  }
  //#else
  let group = 32u * workgroup + local;
  if (group >= group_count()) { return; }
  var sum = 0u;
  for (var word = 32u * group; word < 32u * group + 32u; word++) { sum += countOneBits(bits[word]); }
  bits[sums_at(group)] = sum;
  bits[sums_at(group) + 1u] = 0u;
  //#end
  //#else
  //#if BLOCKS
  if (local == 0u) { skip_wg = select(0u, 1u, workgroup >= active_groups()); }
  if (workgroupUniformLoad(&skip_wg) != 0u) { return; }
  let group = real_group_at(workgroup);
  let word = 32u * group + local;
  let own = countOneBits(bits_of(word));
  cshares[local] = own;
  workgroupBarrier();
  if (local == 0u) {
    var sum = vec2u(0);
    for (var i = 0u; i < 32u; i++) { sum += cshares[i]; }
    bits[sums_at(group)] = sum.x;
    bits[sums_at(group) + 1u] = sum.y;
  }
  //#else
  let group = 32u * workgroup + local;
  if (group >= group_count()) { return; }
  var sum = vec2u(0);
  for (var word = 32u * group; word < 32u * group + 32u; word++) { sum += countOneBits(bits_of(word)); }
  bits[sums_at(group)] = sum.x;
  bits[sums_at(group) + 1u] = sum.y;
  //#end
  //#end
}

// Each invocation adds up its share of the active groups, and then goes through them once more, from the sum of all shares before its own.
var<workgroup> shares: array<vec2u, 32>;
fn add_counts(local: u32) {
  //#if THINNED
  //#if SECOND
  if (local == 0u) { skip_wg = select(0u, 1u, draws[24] == 0u); }
  if (workgroupUniformLoad(&skip_wg) != 0u) { return; }
  //#end
  //#end
  let active = active_groups();
  let each = (active + 31u) / 32u;
  let end = min(each * (local + 1u), active);
  var sum = vec2u(0);
  for (var idx = each * local; idx < end; idx++) {
    let group = real_group_at(idx);
    let at = sums_at(group);
    sum += vec2u(bits[at], bits[at + 1u]);
  }
  shares[local] = sum;
  workgroupBarrier();
  sum = vec2u(0);
  for (var i = 0u; i < local; i++) { sum += shares[i]; }
  for (var idx = each * local; idx < end; idx++) {
    let group = real_group_at(idx);
    let at = sums_at(group);
    let own = vec2u(bits[at], bits[at + 1u]);
    bits[at] = sum.x;
    bits[at + 1u] = sum.y;
    sum += own;
  }
  if (local < 31u) { return; }
  //#if THINNED
  //#if SECOND
  let cap = arrayLength(&missing) - 1u;
  if (sum.x <= cap) {
    missing[0] = sum.x;
    draws[11] = sum.x;
    draws[16] = 0u;
    draws[18] = 0u;
  } else {
    missing[0] = 0u;
    draws[11] = 0u;
    draws[16] = draws[21];
    draws[18] = draws[1];
  }
  draws[24] = 0u;
  //#else
  let total = sum.x;
  let is_raw = total > MOST_LISTED;
  let segs = select(select(0u, total - 1u, total > 1u), draws[20] + 1u, is_raw);
  let w0 = min(segs, clamp(segs / 16u, WAVE0_MIN, WAVE0_MAX));
  let rem = segs - w0;
  let rem_groups = (rem + 1023u) / 1024u;
  visible[0] = select(total, 0x80000000u | (w0 + 1u), is_raw);
  draws[1] = w0;
  draws[6] = w0;
  draws[11] = 0u;
  draws[16] = 0u;
  draws[18] = 0u;
  draws[21] = rem;
  draws[22] = select(0u, total, is_raw);
  draws[24] = rem_groups;
  draws[25] = 1u;
  draws[26] = 1u;
  if (rem > 0u) {
    hiz_buf[0] = hiz_buf[3];
    near_buf[0] = near_buf[3];
  }
  //#end
  //#else
  visible[0] = sum.x;
  missing[0] = sum.y;
  draws[1] = sum.x;
  draws[6] = sum.y;
  //#end
}

fn write_pieces(workgroup: u32, local: u32) {
  if (workgroup >= active_groups()) { return; }
  let group = real_group_at(workgroup);
  let word = 32u * group + local;
  var at = 1u + vec2u(bits[sums_at(group)], bits[sums_at(group) + 1u]);
  //#if THINNED
  //#if SECOND
  let kept = draws[11];
  if (kept == 0u) { return; }
  for (var before = 32u * group; before < word; before++) { at.x += countOneBits(bits[before]); }
  let own_x = bits[word];
  for (var rest = own_x; rest != 0u; rest &= rest - 1u) {
    let r = at.x - 1u;
    if (r < kept) {
      missing[1u + (kept - 1u - r)] = 32u * word + firstTrailingBit(rest);
    }
    at.x++;
  }
  //#else
  if (draws[22] == 0u) {
    for (var before = 32u * group; before < word; before++) { at.x += countOneBits(bits[before]); }
    let own_x = bits[word];
    for (var rest = own_x; rest != 0u; rest &= rest - 1u) {
      visible[at.x] = 32u * word + firstTrailingBit(rest);
      at.x++;
    }
  } else {
    let w0 = draws[1];
    let rem = draws[21];
    let stride = 32u * group_count();
    for (var idx = 32u * group + local; idx <= w0; idx += stride) {
      visible[1u + idx] = rem + idx;
    }
  }
  //#end
  //#else
  for (var before = 32u * group; before < word; before++) { at += countOneBits(bits_of(before)); }
  let own = bits_of(word);
  for (var rest = own.x; rest != 0u; rest &= rest - 1u) {
    visible[at.x] = 32u * word + firstTrailingBit(rest);
    at.x++;
  }
  for (var rest = own.y; rest != 0u; rest &= rest - 1u) {
    missing[at.y] = 32u * word + firstTrailingBit(rest);
    at.y++;
  }
  //#end
}
