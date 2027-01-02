// Put the visible markers of a large plot in the order of their places on the screen. A graphics card works on a part of the picture at a
// time, so it draws small markers several times faster if those that follow each other in the list are also neighbors there. The depth of
// each marker says what is on top, so the order changes nothing in the picture.
//
// The pieces that are missing, as in `hidden.wgsl`, come first, so one list serves both draws of a frame.
//
// The scene has 64 x 64 *cells*, once for the missing markers and once for the others. Three steps follow each other:
//
//     COUNT     count the visible markers of each cell      counts:  3  0  5
//     ADD       find each cell's start and both draw counts
//     PLACE     each marker takes the next place of its cell in the list
//
// `bits` has a bit for each visible piece, as in `hidden.wgsl`. `list` is that of the visible pieces, as in `lists.wgsl`, and after
// it come the counts of all cells, and then their starts. They share a buffer because a browser allows only 8 of them.

const CELLS = 64u;
const COUNTS = 2 * CELLS * CELLS;
const COUNT = 1u;
const ADD = 2u;
const PLACE = 3u;
fn counts() -> u32 { return arrayLength(&list) - 2 * COUNTS; }

var<workgroup> shares: array<u32, 32>;
fn add_counts(local: u32) {
  let first = counts() + COUNTS / 32 * local;
  let end = first + COUNTS / 32;
  var sum = 0u;
  for (var i = first; i < end; i++) { sum += atomicLoad(&list[i]); }
  shares[local] = sum;
  workgroupBarrier();
  sum = 0;
  for (var i = 0u; i < local; i++) { sum += shares[i]; }
  if (local == 16u) { draws_buf[6] = sum; }
  for (var i = first; i < end; i++) {
    atomicStore(&list[COUNTS + i], sum);
    // The next frame counts from 0 again.
    sum += atomicExchange(&list[i], 0);
  }
  if (local == 31u) {
    atomicStore(&list[0], sum);
    draws_buf[1] = sum;
  }
}
fn cell_of(piece: u32) -> u32 {
  let corner = to_clip(position_at(piece));
  let place = vec2f(0.5, -0.5) * corner.xy / max(corner.w, 1e-5) + 0.5;
  let cell = vec2u(clamp(place, vec2f(0), vec2f(0.999)) * f32(CELLS));
  return CELLS * cell.y + cell.x;
}
// Each invocation has 32 pieces.
//#if FIRST
//#if THIRD
const sorting_step = PLACE;
//#else
const sorting_step = COUNT;
//#end
@compute @workgroup_size(32) fn main(@builtin(workgroup_id) id: vec3u, @builtin(local_invocation_index) local: u32) {
  // TRIAL: all pieces, from the last one on.
  //#if MIXES
  //#if SCHEDULE
  if (id.x >= schedule[0]) { return; }
  let group = schedule[3] + schedule[0] - 1 - id.x;
  //#else
  let group = (position_count() - 1) / 1024 - id.x;
  //#end
  let word = 32 * group + 31 - local;
  for (var i = 0u; i < 32; i++) {
    let piece = 32 * word + 31 - i;
    if (piece >= position_count()) { continue; }
    let at = position_at(piece);
    if (!is_point(at)) { continue; }
    let cell = cell_of(piece) + CELLS * CELLS;
    if (sorting_step == COUNT) {
      atomicAdd(&list[counts() + cell], 1);
    } else {
      atomicStore(&list[1 + atomicAdd(&list[counts() + COUNTS + cell], 1)], piece);
    }
  }
  //#else
  //#if SCHEDULE
  let group = id.x + schedule[3];
  //#else
  let group = id.x;
  //#end
  let word = 32 * group + local;
  let missing = bits[32 * (arrayLength(&bits) / 66) + word];
  for (var rest = bits[word]; rest != 0; rest &= rest - 1) {
    let bit = firstTrailingBit(rest);
    let piece = 32 * word + bit;
    let cell = cell_of(piece) + select(CELLS * CELLS, 0, ((missing >> bit) & 1) != 0);
    if (sorting_step == COUNT) {
      atomicAdd(&list[counts() + cell], 1);
    } else {
      atomicStore(&list[1 + atomicAdd(&list[counts() + COUNTS + cell], 1)], piece);
    }
  }
  //#end
}
//#else
@compute @workgroup_size(32) fn main(@builtin(local_invocation_index) local: u32) {
  add_counts(local);
}
//#end
