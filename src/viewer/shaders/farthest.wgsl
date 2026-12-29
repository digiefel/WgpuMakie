// How far the picture is at each place, for `hidden.wgsl`: the largest depth of all pixels in a square, for squares of 2, 4, 8, 16, 32
// and 64 pixels. What lies farther away than that is hidden everywhere in the square.
//
//     pixels       3 5 │ 2 2       squares of 2 pixels    7 4       squares of 4 pixels    9
//                  7 1 │ 4 2                              9 3
//                  ────┼────
//                  9 8 │ 1 1
//                  6 2 │ 3 0
//
// Each workgroup makes all squares inside one *tile* of 64 pixels. `farthest` has the number of tiles from the left to the right of the
// picture, and then 1365 depths for each tile: those of its 32 x 32 squares of 2 pixels, then those of its 16 x 16 squares of 4,
// and so on. Outside of the picture nothing shows, so there the depth is 0.

//#if SAMPLES
@group(0) @binding(0) var depths: texture_depth_multisampled_2d;
//#else
@group(0) @binding(0) var depths: texture_depth_2d;
//#end
@group(0) @binding(1) var<storage, read_write> farthest: array<f32>;

fn farthest_sample(at: vec2u) -> f32 {
  if (any(at >= textureDimensions(depths))) { return 0; }
  let depth = textureLoad(depths, at, 0);
  //#if SAMPLES
  return max(max(depth, textureLoad(depths, at, 1)), max(textureLoad(depths, at, 2), textureLoad(depths, at, 3)));
  //#else
  return depth;
  //#end
}
// The largest depth in a square of 2 pixels, whose left and top pixel is `at`.
fn farthest_pixel(at: vec2u) -> f32 {
  return max(max(farthest_sample(at), farthest_sample(at + vec2u(1, 0))), max(farthest_sample(at + vec2u(0, 1)), farthest_sample(at + vec2u(1, 1))));
}

// Give each place of a tile a depth beyond all others, before `hidden.wgsl` finds the nearest marker there.
fn forget_nearest(tile: vec2u, local: u32, tiles: vec2u) {
  let first = 1 + 1365 * tiles.x * tiles.y + 64 * (256 * (tile.y * tiles.x + tile.x) + local);
  for (var i = first; i < first + 64; i++) { farthest[i] = 2; }
  if (all(tile == vec2u(0)) && local == 0) {
    farthest[0] = f32(tiles.x);
    farthest[arrayLength(&farthest) - 1] = 0;
  }
}

// With a second layer of workgroups, the first one does the above instead.
@compute @workgroup_size(16, 16) fn main(@builtin(workgroup_id) tile: vec3u, @builtin(local_invocation_id) id: vec3u, @builtin(local_invocation_index) local: u32, @builtin(num_workgroups) tiles: vec3u) {
  if (tile.z > 0) { return; }
  if (tiles.z > 1) {
    forget_nearest(tile.xy, local, tiles.xy);
    return;
  }
  let own = 1 + 1365 * (tile.y * tiles.x + tile.x);
  if (all(tile.xy + id.xy == vec2u(0))) { farthest[0] = f32(tiles.x); }
  let corner = 64 * tile.xy + 4 * id.xy;
  for (var k = 0u; k < 4; k++) {
    let part = vec2u(k & 1, k >> 1);
    let square = 2 * id.xy + part;
    farthest[own + 32 * square.y + square.x] = farthest_pixel(corner + 2 * part);
  }
  // Each size comes from the one before.
  var from_start = own;
  var side = 16u;
  while (side > 0) {
    storageBarrier();
    let to_start = from_start + 4 * side * side;
    if (all(id.xy < vec2u(side))) {
      let first = from_start + 2 * (2 * side * id.y + id.x);
      farthest[to_start + side * id.y + id.x] = max(max(farthest[first], farthest[first + 1]), max(farthest[first + 2 * side], farthest[first + 2 * side + 1]));
    }
    from_start = to_start;
    side = side / 2;
  }
}
