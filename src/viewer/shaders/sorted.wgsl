// Put the visible markers of a large plot in the order of their places on the screen. A graphics card works on a part of the picture at a
// time, so it draws small markers several times faster if those that follow each other in the list are also neighbors there. The depth of
// each marker says what is on top, so the order changes nothing in the picture.
//
// The scene has 64 x 64 *cells*. Three computations follow each other:
//
//     FIRST     count the visible markers of each cell      counts:  3  0  5
//     SECOND    add up the counts before each cell          starts:  0  3  3
//     THIRD     each marker takes the next place of its cell in the list
//
// `bits` has a bit for each visible piece, as in `hidden.wgsl`. `list` is that of the visible pieces, as in `lists.wgsl`, and after
// it come the counts of all cells, and then their starts. They share a buffer because a browser allows only 8 of them.

const CELLS = 64u;
fn counts() -> u32 { return arrayLength(&list) - 2 * CELLS * CELLS; }

//#if SECOND
@compute @workgroup_size(1) fn main() {
  let first = counts();
  var sum = 0u;
  for (var i = 0u; i < CELLS * CELLS; i++) {
    atomicStore(&list[first + CELLS * CELLS + i], sum);
    // The next picture counts from 0 again.
    sum += atomicExchange(&list[first + i], 0);
  }
}
//#else
fn cell_of(piece: u32) -> u32 {
  let corner = piece_corner(piece, 0);
  let place = vec2f(0.5, -0.5) * corner.xy / max(corner.w, 1e-5) + 0.5;
  let cell = vec2u(clamp(place, vec2f(0), vec2f(0.999)) * f32(CELLS));
  return CELLS * cell.y + cell.x;
}
// Each invocation has 32 pieces.
@compute @workgroup_size(32) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  let word = 32 * group.x + local;
  for (var rest = bits[word]; rest != 0; rest &= rest - 1) {
    let piece = 32 * word + firstTrailingBit(rest);
    let cell = cell_of(piece);
    //#if FIRST
    atomicAdd(&list[counts() + cell], 1);
    //#else
    atomicStore(&list[1 + atomicAdd(&list[counts() + CELLS * CELLS + cell], 1)], piece);
    //#end
  }
}
//#end
