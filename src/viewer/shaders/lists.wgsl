// Turn visibility/thinning bits into compacted piece/point lists via COUNT (1), ADD (2), WRITE (3).
// Dense lines (`THINNED`):
//   Pass 1: preserves thinning bits in Half 0; writes all thinned points into `visible[1..]`.
//           `workgroups.y == 4u` re-enables `hiz_buf` when `reuse_points!` keeps a prior selection with `draws[DRAW_REM] > 0`.
//   Pass 2 (`THINNED | SECOND`): compacts Wave 1 visibility bits from Half 1 into `missing[1..]` newest-first.
//           On overflow, sets `OVERFLOW_FLAG` in `missing[0]` so `common.wgsl` draws raw `rem - 1 - i` with `firstInstance = 0`.
// Mirrors the 20-word `selection.draws` layout in `large.jl`.
const COUNT = 1u;
const ADD = 2u;
const WRITE = 3u;
const DRAW_DISPATCH_X = 0u;
const DRAW_REM = 3u;
const DRAW_WAVE0_COUNT = 5u;
const DRAW_WAVE0_GATED_COUNT = 10u;
const DRAW_WAVE1_COUNT = 15u;
const DRAW_GROUPS = 19u;
const OVERFLOW_FLAG = 0x80000000u;
//#if THINNED
const WAVE0_MIN = 65536u;
const WAVE0_MAX = 262144u;
//#end

@group(0) @binding(0) var<storage, read_write> bits: array<u32>;
@group(0) @binding(1) var<storage, read_write> visible: array<u32>;
@group(0) @binding(2) var<storage, read_write> missing: array<u32>;
//#if FIRST
@group(0) @binding(3) var<storage, read> draws: array<u32>;
//#else
@group(0) @binding(3) var<storage, read_write> draws: array<u32>;
//#if THINNED
@group(0) @binding(4) var<storage, read_write> hiz_buf: array<u32>;
//#end
//#end

fn stride_groups() -> u32 { return arrayLength(&bits) / 66; }
fn bits_of(word: u32) -> vec2u {
  let half = 32 * stride_groups();
  //#if THINNED
  //#if SECOND
  return vec2u(bits[half + word], 0);
  //#else
  return vec2u(bits[word], 0);
  //#end
  //#else
  return vec2u(bits[word], bits[half + word]);
  //#end
}
fn sums_at(group: u32) -> u32 { return 64 * stride_groups() + 2 * group; }
fn active_groups() -> u32 {
  //#if THINNED
  //#if SECOND
  return select(0u, (draws[DRAW_REM] + 1023) / 1024, draws[DRAW_DISPATCH_X] != 0);
  //#else
  return draws[DRAW_GROUPS];
  //#end
  //#else
  return draws[DRAW_GROUPS];
  //#end
}

var<workgroup> skip_wg: u32;
var<workgroup> shares: array<vec2u, 32>;

@compute @workgroup_size(32) fn main(@builtin(workgroup_id) id: vec3u, @builtin(local_invocation_index) local: u32, @builtin(num_workgroups) workgroups: vec3u) {
  if (id.y > 0) { return; }
  //#if THINNED
  //#if SECOND
  if (local == 0) { skip_wg = u32(draws[DRAW_REM] == 0 || draws[DRAW_DISPATCH_X] == 0); }
  if (workgroupUniformLoad(&skip_wg) != 0) { return; }
  //#else
  if (workgroups.y == 4) {
    if (local == 0) {
      draws[DRAW_WAVE0_GATED_COUNT] = draws[DRAW_WAVE0_COUNT];
      draws[DRAW_DISPATCH_X] = (draws[DRAW_REM] + 1023) / 1024;
      if (draws[DRAW_REM] > 0) { hiz_buf[0] = hiz_buf[3]; }
    }
    return;
  }
  //#end
  //#end
  //#if THIRD
  write_pieces(id.x, local);
  //#else
  //#if FIRST
  count_bits(id.x, local);
  //#else
  if (workgroups.y == COUNT) { count_bits(id.x, local); }
  else if (workgroups.y == ADD) { add_counts(local); }
  else { write_pieces(id.x, local); }
  //#end
  //#end
}

fn count_bits(group: u32, local: u32) {
  if (local == 0) { skip_wg = u32(group >= active_groups()); }
  if (workgroupUniformLoad(&skip_wg) != 0) { return; }
  shares[local] = countOneBits(bits_of(32 * group + local));
  workgroupBarrier();
  if (local != 0) { return; }
  var sum = vec2u(0);
  for (var i = 0u; i < 32; i++) { sum += shares[i]; }
  bits[sums_at(group)] = sum.x;
  bits[sums_at(group) + 1] = sum.y;
}

//#if FIRST
//#else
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
  if (local < 31) { return; }
  //#if THINNED
  //#if SECOND
  if (sum.x < arrayLength(&missing)) {
    missing[0] = sum.x;
    draws[DRAW_WAVE1_COUNT] = sum.x;
  } else {
    missing[0] = OVERFLOW_FLAG | draws[DRAW_REM];
    draws[DRAW_WAVE1_COUNT] = draws[DRAW_REM];
  }
  //#else
  let total = sum.x;
  let segs = select(0u, total - 1, total > 1);
  let w0 = min(segs, clamp(segs / 8, WAVE0_MIN, WAVE0_MAX));
  let rem = segs - w0;
  visible[0] = total;
  draws[DRAW_DISPATCH_X] = (rem + 1023) / 1024;
  draws[1] = 1;
  draws[2] = 1;
  draws[DRAW_REM] = rem;
  draws[DRAW_WAVE0_COUNT] = w0;
  draws[DRAW_WAVE0_GATED_COUNT] = w0;
  draws[DRAW_WAVE1_COUNT] = 0;
  if (rem > 0) { hiz_buf[0] = hiz_buf[3]; }
  //#end
  //#else
  visible[0] = sum.x;
  missing[0] = sum.y;
  draws[1] = sum.x;
  draws[6] = sum.y;
  //#end
}
//#end

fn write_pieces(group: u32, local: u32) {
  if (group >= active_groups()) { return; }
  let word = 32 * group + local;
  //#if THINNED
  //#if SECOND
  let kept = missing[0];
  if (kept == 0 || (kept & OVERFLOW_FLAG) != 0) { return; }
  //#end
  //#end
  var at = 1 + vec2u(bits[sums_at(group)], bits[sums_at(group) + 1]);
  for (var before = 32 * group; before < word; before++) { at += countOneBits(bits_of(before)); }
  let own = bits_of(word);
  for (var rest = own.x; rest != 0; rest &= rest - 1) {
    let piece = 32 * word + firstTrailingBit(rest);
    //#if THINNED
    //#if SECOND
    let r = at.x - 1;
    if (r < kept) { missing[kept - r] = piece; }
    //#else
    visible[at.x] = piece;
    //#end
    //#else
    visible[at.x] = piece;
    //#end
    at.x++;
  }
  //#if THINNED
  //#else
  for (var rest = own.y; rest != 0; rest &= rest - 1) {
    missing[at.y] = 32 * word + firstTrailingBit(rest);
    at.y++;
  }
  //#end
}
