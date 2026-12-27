// Find how far each piece of a plot is from the user, for `order.wgsl`. The shader of the plot says where the corners of a piece are.
//
// `list` gets the distances of the pieces, as whole numbers that have the same order, after its `RUNS` words. Two numbers say how far away the nearest and
// the farthest piece of all plots are: `distances` has the largest of all numbers, and the largest of all their complements, because 0 is what
// `order.wgsl` leaves there for the next frame.

const RUNS = 257u;
// A piece that is not drawn, and one that lies in front of all others.
const MISSING = 0xffffffffu;
const IN_FRONT = 0u;

fn distance_of(piece: u32) -> u32 {
  if (plot.overdraw > 0) { return IN_FRONT; }
  let first = piece_corner(piece, 0);
  let last = piece_corner(piece, PIECE_CORNERS - 1);
  // A missing point, or one beyond all that the camera shows.
  if ((first.z == 2 && first.w == 1) || (last.z == 2 && last.w == 1)) { return MISSING; }
  // A triangle has three corners. In all other pieces, the first and the last one lie opposite to each other.
  var middle = 0.5 * (first + last);
  if (PIECE_CORNERS == 3) { middle = (2 * middle + piece_corner(piece, 1)) / 3; }
  // Space 4 is the scene as the camera sees it, along -z. Where the camera makes far things smaller, all that lies behind it counts as next to it.
  let place = scene.from_clip[4] * vec4f(middle.xy, 2 * middle.z - middle.w, middle.w);
  var distance = -place.z / place.w;
  if (!(abs(distance) < 1e30)) { return MISSING; }
  if (scene.to_clip[4][3][3] == 0) { distance = max(distance, 0); }
  // The bits of positive decimal numbers have the order of the numbers, and those of negative ones the opposite order.
  let bits = bitcast<u32>(distance);
  return select(bits | 0x80000000u, ~bits, bits >= 0x80000000u);
}

@compute @workgroup_size(64) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  // Each invocation has 16 pieces.
  let first = 16 * (64 * group.x + local);
  var nearest = 0u;
  var farthest = 0u;
  for (var piece = first; piece < min(first + 16, piece_count()); piece++) {
    let own = distance_of(piece);
    list[RUNS + u32(plot.first_in_order.x) + piece] = own;
    if (own != MISSING && own != IN_FRONT) {
      nearest = max(nearest, ~own);
      farthest = max(farthest, own);
    }
  }
  if (farthest > 0) {
    atomicMax(&distances[0], nearest);
    atomicMax(&distances[1], farthest);
  }
}
