// Find the pieces of a large plot that something nearer hides whole. This follows the shader of the plot, whose `piece_corner` says where
// the corners of a piece are, and `piece_reach` how many pixels it goes beyond them. `large.jl` explains when this runs.
//
// `bits` has a bit for each piece that is visible, then a bit for each one that is *missing*, which is visible and was not drawn yet, and
// then what `lists.wgsl` needs. `farthest` is that of `farthest.wgsl`.

// The largest depth in the square of 2^k pixels, from k = 1 to 6, that has the pixel `at`.
fn farthest_at(at: vec2u, k: u32) -> f32 {
  let tile = at >> vec2u(6);
  let place = (at & vec2u(63)) >> vec2u(k);
  // The larger squares of a tile come after the smaller ones: 1024, 256, 64, … of them.
  let before = (4096u - (4096u >> (2 * k - 2))) / 3;
  return farthest[1 + 1365 * (tile.y * u32(farthest[0]) + tile.x) + before + (place.y << (6 - k)) + place.x];
}

fn is_visible(piece: u32) -> bool {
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
  // The places in a pixel where the graphics card keeps a color lie up to half a pixel from its center.
  let reach = piece_reach(piece) + 0.5;
  low -= reach;
  high += reach;
  if (any(high < vec2f(0)) || any(low > scene.size)) { return false; }
  low = clamp(low, vec2f(0), scene.size - 1);
  high = clamp(high, vec2f(0), scene.size - 1);
  // The graphics card may round the depth of the piece in another way, which must not hide the piece behind itself.
  //#if LAYERS
  nearest = bitcast<f32>(bitcast<u32>(nearest) - 2);
  //#else
  nearest -= 1e-6;
  //#end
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
  //#if SEE_THROUGH
  // It hides nothing, so nothing of it is drawn before this test.
  bits[words + word] = now;
  //#else
  bits[words + word] = now & ~bits[word];
  //#end
  bits[word] = now;
}
