// Find the pieces of a large plot that something nearer hides whole. This follows the shader of the plot, whose `piece_corner` says where
// the corners of a piece are, `piece_reach` how many pixels it goes beyond them, and `is_out_of_view` whether it surely lies outside of the scene. `large.jl` explains when this runs.
//
// `bits` has a bit for each piece that is visible, then a bit for each one that is *missing*, which is visible and was not drawn yet, and
// then what `lists.wgsl` needs. `farthest` is that of `farthest.wgsl`.

//#if BLOCKS
// The usual visibility test builds the boxes on its first pass. Their coordinates stay valid across camera and style changes.
// One workgroup handles 1024 pieces. Its first invocation tests all eight corners against the same four planes.
struct Block { low: vec3f, ready: u32, high: vec3f }
const BUILD = 1u;
const SKIP = 2u;
var<workgroup> action: u32;
fn outside(box: Block) -> bool {
  if (box.low.x > box.high.x) { return true; }
  let edge = 1 + 2 * group_reach() / scene.size;
  var beyond = vec4f(1e38);
  for (var i = 0u; i < 8; i++) {
    let at = to_clip(select(box.low, box.high, vec3<bool>((i & 1) != 0, (i & 2) != 0, (i & 4) != 0)));
    // A box that crosses the eye plane needs individual tests.
    if (!(at.w > 1e-5)) { return false; }
    beyond = min(beyond, vec4f(at.xy - at.w * edge, -at.xy - at.w * edge));
  }
  return any(beyond > vec4f(0));
}
fn group_action(group: u32, local: u32) -> u32 {
  if (local == 0) {
    let box = blocks[group];
    if (box.ready == 0) { action = BUILD; }
    else { action = select(0u, SKIP, outside(box)); }
  }
  return workgroupUniformLoad(&action);
}

//#if FINDS
//#else
var<workgroup> bounds: array<Block, 32>;
fn measure_group(group: u32, local: u32) {
  let range = group_points(1024 * group, min(1024 * (group + 1), piece_count()));
  var box = Block(vec3f(1e38), 1u, vec3f(-1e38));
  for (var i = range.x + local; i < range.y; i += 32) {
    let p = position_at(i);
    if (is_point(p)) { box.low = min(box.low, p); box.high = max(box.high, p); }
  }
  bounds[local] = box;
  workgroupBarrier();
  if (local == 0) {
    for (var i = 1; i < 32; i++) {
      box.low = min(box.low, bounds[i].low);
      box.high = max(box.high, bounds[i].high);
    }
    blocks[group] = box;
  }
}
//#end
//#end

//#if NEAREST
// Of the markers whose centers lie in one place, a quarter of a pixel, only the nearest one is drawn: see `large.jl`. After the squares,
// `farthest` has the depth of that marker for each place, tile by tile. `at` is where the place of the marker's center is in `farthest`, or
// 0 if the marker is drawn in any case. The last number of `farthest` is 2 if a place has several colors, and then all markers are drawn. The bits of depths have the same order as the depths, because none is negative.
struct Center { at: u32, depth: u32 }
fn center_of(piece: u32) -> Center {
  if (is_out_of_view(piece)) { return Center(0, 0); }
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
// The bits of the number 2.
const MIXED = 0x40000000u;
fn tile_columns() -> u32 { return u32(bitcast<f32>(atomicLoad(&farthest[0]))); }

@compute @workgroup_size(64) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  //#if BLOCKS
  if (group_action(group.x, local) == SKIP) { return; }
  //#end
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
    atomicMin(&farthest[center.at], center.depth);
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
  if (is_out_of_view(piece)) { return false; }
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
  var end = min(32 * word + 32, piece_count());
  //#if BLOCKS
  let step = group_action(group.x, local);
  if (step == BUILD) { measure_group(group.x, local); }
  // An invisible group still has to clear its bits from the previous view.
  if (step == SKIP) { end = 0; }
  //#end
  for (var piece = 32 * word; piece < end; piece++) {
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
