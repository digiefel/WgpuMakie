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

// Whether nothing of the pixels from `first` to `last` is farther than `nearest`: 1 if so, 0 if not, 2 if they are too few or too many.
fn covers_inside(first: vec2i, last: vec2i, nearest: f32) -> u32 {
  let count = last - first + 1;
  if (any(count < vec2i(3))) { return 2; }
  let least = min(count.x, count.y);
  let level = select(select(0u, 1u, least >= 4), 2u, least >= 8);
  let side = i32(select(1u, 2u << level, level > 0));
  let steps = (count + side - 1) / side;
  if (any(steps > vec2i(4))) { return 2; }
  let width = 64 * i32(farthest[0]);
  let height = 64 * ((i32((arrayLength(&farthest) - 1) / (3 * 4096 + 1365) / u32(farthest[0])) * 64 + 63) / 64);
  let start = 1 + 1365 * (width / 64) * (height / 64) + i32(level) * width * height;
  for (var y = 0; y < steps.y; y++) {
    for (var x = 0; x < steps.x; x++) {
      let at = min(first + side * vec2i(x, y), last + 1 - side);
      if (farthest[start + width * at.y + at.x] >= nearest) { return 0; }
    }
  }
  return 1;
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
  let inner_low = low + 1;
  let inner_high = high - 1;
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
  //#if SEE_THROUGH
  //#else
  if (PIECE_CORNERS == 4) {
    let spare = clamp((min(inner_high.x - inner_low.x, inner_high.y - inner_low.y) - 4) / 4, 0, 0.5);
    let covers = covers_inside(vec2i(scene.corner) + vec2i(ceil(max(inner_low + spare, vec2f(0)))), vec2i(scene.corner) + vec2i(floor(min(inner_high - spare, scene.size))) - 1, nearest);
    if (covers < 2) { return covers == 0; }
  }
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

// Each invocation tests 32 pieces. The first round tests all, and lets only some of the missing pieces be drawn. The second one tests
// the rest of them, because those that were drawn since hide most of the others.
@compute @workgroup_size(32) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  let word = 32 * group.x + local;
  let words = 32 * (arrayLength(&bits) / 98);
  let is_second = bits[arrayLength(&bits) - 1] == 1;
  let tested = select(0xffffffffu, bits[2 * words + word], is_second);
  var now = 0u;
  for (var rest = tested; rest != 0; rest &= rest - 1) {
    let bit = firstTrailingBit(rest);
    let piece = 32 * word + bit;
    if (piece >= piece_count()) { break; }
    now |= select(0u, 1u, is_visible(piece)) << bit;
  }
  //#if SEE_THROUGH
  // It hides nothing, so nothing of it is drawn before this test.
  if (!is_second) {
    bits[word] = now;
    bits[words + word] = now;
  }
  //#else
  if (is_second) {
    bits[words + word] = now;
    bits[word] &= ~(tested & ~now);
  } else {
    let missing = now & ~bits[word];
    let chosen = 0x00010001u << ((word * 2654435769u) >> 28);
    bits[word] = now;
    bits[words + word] = missing & chosen;
    bits[2 * words + word] = missing & ~chosen;
  }
  //#end
}
