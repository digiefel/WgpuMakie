// Find the pieces of a large plot that something nearer hides whole. This follows the shader of the plot, whose `piece_corner` says where
// the corners of a piece are, and `piece_reach` how many pixels it goes beyond them. `large.jl` explains when this runs.
//
// `bits` has a bit for each piece that is visible, then a bit for each one that is *missing*, which is visible and was not drawn yet, and
// then what `lists.wgsl` needs. `farthest` is that of `farthest.wgsl`.

//#if NEAREST
// Of the markers whose centers lie in one place, a quarter of a pixel, only the nearest one is drawn: see `large.jl`. After the squares,
// `farthest` has the depth of that marker for each place, tile by tile. `at` is where the place of the marker's center is in `farthest`, or
// 0 if the marker is drawn in any case. The last number of `farthest` is 2 if a place has several colors, and then all markers are drawn. The bits of depths have the same order as the depths, because none is negative.
struct Center { at: u32, depth: u32 }
fn center_of(piece: u32) -> Center {
  let corner = corner_of(piece, 0);
  let a = corner.at;
  let b = piece_corner(piece, 3);
  if (!(a.w > 1e-5)) { return Center(0, 0); }
  // Many markers in one pixel, each smaller than a pixel, cover more of it together than a few of them do.
  if (min(corner.pixels.x, corner.pixels.y) * plot.filled < 2) { return Center(0, 0); }
  let place = (vec2f(0.25, -0.25) * (a.xy + b.xy) / a.w + 0.5) * scene.size;
  if (any(place < vec2f(0)) || any(place >= scene.size)) { return Center(0, 0); }
  let half = vec2u(2 * (scene.corner + place));
  let columns = tile_columns();
  let tile = half >> vec2u(7);
  let own = half & vec2u(127);
  let tiles = (arrayLength(&farthest) - 1) / (1365 + 16384);
  return Center(1 + 1365 * tiles + 16384 * (tile.y * columns + tile.x) + 128 * own.y + own.x, bitcast<u32>(a.z / a.w));
}
//#end

//#if FINDS
// The bits of the number 2, a depth beyond all others, for a place without a marker. The last number has it if a place has several colors.
const EMPTY = 0x40000000u;
const MIXED = EMPTY;
fn tile_columns() -> u32 { return u32(bitcast<f32>(atomicLoad(&farthest[0]))); }

@compute @workgroup_size(64) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32, @builtin(num_workgroups) workgroups: vec3u) {
  if (group.y > 0) { return; }
  // The places of this plot are emptied for the next one. The same shader finds them, so that it rounds as before and misses none.
  let empties = workgroups.y > 1;
  if (empties && all(vec2u(group.x, local) == vec2u(0))) { atomicStore(&farthest[arrayLength(&farthest) - 1], 0); }
  // Each invocation has 16 pieces.
  let first = 16 * (64 * group.x + local);
  //#if MIXES
  if (atomicLoad(&farthest[arrayLength(&farthest) - 1]) == MIXED) { return; }
  //#end
  for (var piece = first; piece < min(first + 16, piece_count()); piece++) {
    let center = center_of(piece);
    if (center.at == 0 || shows_nothing(color_at(piece))) { continue; }
    //#if MIXES
    // The depth of the nearest marker is its layer, which says which marker it is.
    let nearest = atomicLoad(&farthest[center.at]);
    let color = color_at(piece + (center.depth - nearest + 2) / 4);
    if (any(abs(final_color(color_at(piece)) - final_color(color)) > vec4f(0.03))) { atomicStore(&farthest[arrayLength(&farthest) - 1], MIXED); }
    //#else
    if (empties) { atomicStore(&farthest[center.at], EMPTY); } else { atomicMin(&farthest[center.at], center.depth); }
    //#end
  }
}
//#else
fn tile_columns() -> u32 { return u32(farthest[0]); }

// The largest depth in the square of 2^k pixels, from k = 1 to 6, that has the pixel `at`.
fn farthest_at(at: vec2u, k: u32) -> f32 {
  let tile = at >> vec2u(6);
  let place = (at & vec2u(63)) >> vec2u(k);
  // The larger squares of a tile come after the smaller ones: 1024, 256, 64, … of them.
  let before = (4096u - (4096u >> (2 * k - 2))) / 3;
  return farthest[1 + 1365 * (tile.y * u32(farthest[0]) + tile.x) + before + (place.y << (6 - k)) + place.x];
}

//#if NEAREST
// Whether a nearer marker has its center in the same place, and all markers there have one color.
fn is_covered(piece: u32) -> bool {
  let center = center_of(piece);
  // The computation that found the nearest one may round a depth in another way.
  return center.at > 0 && farthest[arrayLength(&farthest) - 1] == 0 && center.depth > bitcast<u32>(farthest[center.at]) + 2;
}
//#end

//#if DROPS
// Drop the markers of the last frame that are no longer the nearest in their places. Each invocation looks at 16 of them.
@compute @workgroup_size(64) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  let first = 1 + 16 * (64 * group.x + local);
  for (var i = first; i < min(first + 16, 1 + list[0]); i++) {
    if (is_covered(list[i])) { list[i] = DROPPED; }
  }
}
//#else
fn is_visible(piece: u32) -> bool {
  //#if NEAREST
  if (is_covered(piece)) { return false; }
  //#end
  // The rectangle around the piece in pixels of the scene, and the depth of its nearest corner.
  var low = vec2f(1e30);
  var high = vec2f(-1e30);
  var nearest = 1e30;
  for (var i = 0u; i < PIECE_CORNERS; i++) {
    let corner = piece_corner(piece, i);
    // Part of it is behind the camera, so the rectangle is unknown.
    if (!(corner.w > 1e-5)) { return true; }
    let at = (vec2f(0.5, -0.5) * corner.xy / corner.w + 0.5) * scene.size;
    low = min(low, at);
    high = max(high, at);
    nearest = min(nearest, corner.z / corner.w);
  }
  // A piece colors the pixels whose center it covers. The half pixel is for the rounding of the graphics card.
  let reach = piece_reach(piece) + 0.5;
  low -= reach;
  high += reach;
  if (any(high < vec2f(0)) || any(low > scene.size)) { return false; }
  low = clamp(low, vec2f(0), scene.size - 1);
  high = clamp(high, vec2f(0), scene.size - 1);
  // The graphics card may round the depth of the piece in another way, which must not hide the piece behind itself.
  nearest = select(nearest - 1e-6, bitcast<f32>(bitcast<u32>(nearest) - 2), has_layers());
  let first = vec2u(scene.corner + low);
  let last = vec2u(scene.corner + high);
  // The smallest squares of which at most 4 x 4 cover the piece.
  var k = 1u;
  while (k < 6 && any((last >> vec2u(k)) - (first >> vec2u(k)) > vec2u(3))) { k++; }
  if (any((last >> vec2u(k)) - (first >> vec2u(k)) > vec2u(3))) { return true; }
  for (var y = first.y >> k; y <= last.y >> k; y++) {
    for (var x = first.x >> k; x <= last.x >> k; x++) {
      if (farthest_at(vec2u(x, y) << vec2u(k), k) >= nearest) { return true; }
    }
  }
  return false;
}

// Each invocation tests 32 pieces.
@compute @workgroup_size(32) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  let word = 32 * group.x + local;
  let words = 32 * (arrayLength(&bits) / 66);
  var now = 0u;
  for (var piece = 32 * word; piece < min(32 * word + 32, piece_count()); piece++) {
    now |= select(0u, 1u, is_visible(piece)) << (piece % 32);
  }
  //#if TRANSPARENCY
  // It hides nothing, so nothing of it is drawn before this test.
  bits[words + word] = now;
  //#else
  bits[words + word] = now & ~bits[word];
  //#end
  bits[word] = now;
}
//#end
//#end
