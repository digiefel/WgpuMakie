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
// `bits` has a bit for each visible piece, as in `hidden.wgsl`. `cells` has the counts of all cells, and then their starts.

const CELLS = 64u;

//#if SECOND
@compute @workgroup_size(1) fn main() {
  var sum = 0u;
  for (var i = 0u; i < CELLS * CELLS; i++) {
    atomicStore(&cells[CELLS * CELLS + i], sum);
    // The next picture counts from 0 again.
    sum += atomicExchange(&cells[i], 0);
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
    atomicAdd(&cells[cell], 1);
    //#else
    list[1 + atomicAdd(&cells[CELLS * CELLS + cell], 1)] = piece;
    //#end
  }
}
//#end
