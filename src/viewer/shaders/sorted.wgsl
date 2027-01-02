// Put the visible markers of a large plot in the order of their places on the screen. A graphics card works on a part of the picture at a
// time, so it draws small markers several times faster if those that follow each other in the list are also neighbors there. The depth of
// each marker says what is on top, so the order changes nothing in the picture.
//
// The pieces that are missing, as in `hidden.wgsl`, come first, so one list serves both draws of a frame.
//
// The scene has 64 x 64 *cells*, once for the missing markers and once for the others. Three steps follow each other, in one shader, as in `lists.wgsl`:
//
//     COUNT     count the visible markers of each cell      counts:  3  0  5
//     ADD       add up the counts before each cell          starts:  0  3  3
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

// In 32 shares, as in `lists.wgsl`.
var<workgroup> shares: array<u32, 32>;
fn add_counts(local: u32) {
  let first = counts() + COUNTS / 32 * local;
  var sum = 0u;
  for (var i = first; i < first + COUNTS / 32; i++) { sum += atomicLoad(&list[i]); }
  shares[local] = sum;
  workgroupBarrier();
  sum = 0;
  for (var i = 0u; i < local; i++) { sum += shares[i]; }
  for (var i = first; i < first + COUNTS / 32; i++) {
    atomicStore(&list[COUNTS + i], sum);
    // The next frame counts from 0 again.
    sum += atomicExchange(&list[i], 0);
  }
}
fn cell_of(piece: u32) -> u32 {
  let corner = piece_corner(piece, 0);
  let place = vec2f(0.5, -0.5) * corner.xy / max(corner.w, 1e-5) + 0.5;
  let cell = vec2u(clamp(place, vec2f(0), vec2f(0.999)) * f32(CELLS));
  return CELLS * cell.y + cell.x;
}
var<workgroup> skip_wg: u32;
// Each invocation has 32 pieces.
@compute @workgroup_size(32) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32, @builtin(num_workgroups) workgroups: vec3u) {
  if (group.y > 0) { return; }
  if (local == 0u) {
    var skip = select(0u, 1u, (atomicLoad(&list[0]) & 0x80000000u) != 0u);
    //#if BLOCKS
    if (dispatch_buf[0] == 0u) { skip = 1u; }
    //#end
    skip_wg = skip;
  }
  if (workgroupUniformLoad(&skip_wg) != 0u) { return; }
  //#if FIRST
  let step = COUNT;
  //#else
  //#if THIRD
  let step = PLACE;
  //#else
  let step = workgroups.y;
  //#end
  //#end
  if (step == ADD) {
    add_counts(local);
    return;
  }
  //#if BLOCKS
  let total_groups = arrayLength(&bits) / 67u;
  let real_group = select(dispatch_buf[4u + group.x], group.x, (dispatch_buf[3] & 0x80000000u) != 0u);
  let word = 32u * real_group + local;
  //#else
  let total_groups = arrayLength(&bits) / 66u;
  let word = 32u * group.x + local;
  //#end
  let missing = bits[32u * total_groups + word];
  for (var rest = bits[word]; rest != 0; rest &= rest - 1) {
    let bit = firstTrailingBit(rest);
    let piece = 32u * word + bit;
    let cell = cell_of(piece) + select(CELLS * CELLS, 0u, ((missing >> bit) & 1u) != 0u);
    if (step == COUNT) {
      atomicAdd(&list[counts() + cell], 1u);
    } else {
      atomicStore(&list[1u + atomicAdd(&list[counts() + COUNTS + cell], 1u)], piece);
    }
  }
}
