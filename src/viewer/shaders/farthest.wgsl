// How far the picture is at each place, for `hidden.wgsl`:
//   - In depth mode: the largest depth of all pixels in a square (for 2..64 px tiles and scene-aligned 16x16 / 4x4 / 1x1).
//     What lies farther away than that is hidden everywhere in the square.
//   - In `UNDER` mode: the largest remaining transmittance `max(1 - alpha, 0)` (0 once `alpha >= 254/255`).
//     What has `nearest > max_transmittance` (i.e. `max_transmittance < 0.004`) is fully covered everywhere in the square.
//
// Buffer layout (`farthest`):
//   0             : tile_columns (f32)
//   1..4          : active scene rect (corner.x, corner.y, size.x, size.y)
//   5..260        : 16x16 scene-aligned coarse grid
//   261..276      : 4x4 reduced grid
//   277           : 1x1 scene root
//   278..         : 1365 depths per 64x64 tile (32x32 of 2px, 16x16 of 4px, ..., 1x1 of 64px)
//   after tiles   : optional nearest-place array
//   end - 1       : MIXED flag
const TILE_START = 278u;

//#if UNDER
@group(0) @binding(0) var plots: texture_2d<f32>;
//#else
//#if SAMPLES
@group(0) @binding(0) var depths: texture_depth_multisampled_2d;
//#else
@group(0) @binding(0) var depths: texture_depth_2d;
//#end
//#end
@group(0) @binding(1) var<storage, read_write> farthest: array<f32>;

fn value_at(at: vec2u) -> f32 {
  //#if UNDER
  if (any(at >= textureDimensions(plots))) { return 1.0; }
  let a = textureLoad(plots, at, 0).a;
  return select(max(1.0 - a, 0.0), 0.0, a >= 254.0 / 255.0);
  //#else
  if (any(at >= textureDimensions(depths))) { return 0.0; }
  let depth = textureLoad(depths, at, 0);
  //#if SAMPLES
  return max(max(depth, textureLoad(depths, at, 1)), max(textureLoad(depths, at, 2), textureLoad(depths, at, 3)));
  //#else
  return depth;
  //#end
  //#end
}

//#if SECOND
// Scene-aligned 16x16 coarse reduction strictly inside [farthest[1..2], farthest[1..2] + farthest[3..4]).
// Loops over cells with stride `tiles.xy` so it works for any viewport size and is 0-workgroup skipped when dispatch_hiz[0] == 0.
var<workgroup> sm: array<f32, 64>;
var<workgroup> has_scene: u32;
@compute @workgroup_size(8, 8) fn main(@builtin(workgroup_id) tile: vec3u, @builtin(local_invocation_id) id: vec3u, @builtin(local_invocation_index) local: u32, @builtin(num_workgroups) tiles: vec3u) {
  let sx = farthest[1];
  let sy = farthest[2];
  let sw = farthest[3];
  let sh = farthest[4];
  if (local == 0u) { has_scene = select(0u, 1u, sw > 0.0 && sh > 0.0); }
  if (workgroupUniformLoad(&has_scene) == 0u) { return; }
  for (var cy = tile.y; cy < 16u; cy += tiles.y) {
    let y0 = u32(max(floor(sy + sh * f32(cy) / 16.0), 0.0));
    let y1 = u32(max(ceil(sy + sh * f32(cy + 1u) / 16.0), f32(y0 + 1u)));
    for (var cx = tile.x; cx < 16u; cx += tiles.x) {
      let x0 = u32(max(floor(sx + sw * f32(cx) / 16.0), 0.0));
      let x1 = u32(max(ceil(sx + sw * f32(cx + 1u) / 16.0), f32(x0 + 1u)));
      var m = 0.0;
      for (var y = y0 + id.y; y < y1; y += 8u) {
        for (var x = x0 + id.x; x < x1; x += 8u) {
          m = max(m, value_at(vec2u(x, y)));
        }
      }
      sm[local] = m;
      workgroupBarrier();
      for (var stride = 32u; stride > 0u; stride >>= 1u) {
        if (local < stride) { sm[local] = max(sm[local], sm[local + stride]); }
        workgroupBarrier();
      }
      if (local == 0u) { farthest[5u + 16u * cy + cx] = sm[0]; }
      workgroupBarrier();
    }
  }
}
//#else
//#if THIRD
// Reduce 16x16 coarse grid (farthest[5..260]) -> 4x4 (farthest[261..276]) -> 1x1 (farthest[277]).
var<workgroup> sm4: array<f32, 16>;
@compute @workgroup_size(16) fn main(@builtin(workgroup_id) tile: vec3u, @builtin(local_invocation_index) local: u32) {
  if (tile.x > 0u || tile.y > 0u) { return; }
  let bx = (local & 3u) * 4u;
  let by = (local >> 2u) * 4u;
  var m = 0.0;
  for (var dy = 0u; dy < 4u; dy++) {
    for (var dx = 0u; dx < 4u; dx++) {
      m = max(m, farthest[5u + 16u * (by + dy) + (bx + dx)]);
    }
  }
  farthest[261u + local] = m;
  sm4[local] = m;
  workgroupBarrier();
  if (local == 0u) {
    var r = 0.0;
    for (var i = 0u; i < 16u; i++) { r = max(r, sm4[i]); }
    farthest[277u] = r;
  }
}
//#else
// The largest value in a square of 2 pixels, whose left and top pixel is `at`.
fn farthest_pixel(at: vec2u) -> f32 {
  return max(max(value_at(at), value_at(at + vec2u(1, 0))), max(value_at(at + vec2u(0, 1)), value_at(at + vec2u(1, 1))));
}

// Give each place of a tile a depth beyond all others, before `hidden.wgsl` finds the nearest marker or segment there.
fn forget_nearest(tile: vec2u, local: u32, tiles: vec2u) {
  let tile_count = tiles.x * tiles.y;
  let total_per = (arrayLength(&farthest) - (TILE_START + 1u)) / tile_count;
  if (total_per <= 1365u) { return; }
  let per_tile = total_per - 1365u;
  let each = per_tile / 256u;
  let first = TILE_START + 1365u * tile_count + each * (256u * (tile.y * tiles.x + tile.x) + local);
  for (var i = first; i < first + each; i++) { farthest[i] = 2.0; }
  if (all(tile == vec2u(0)) && local == 0) {
    farthest[0] = f32(tiles.x);
    farthest[arrayLength(&farthest) - 1] = 0.0;
  }
}

// With a second layer of workgroups, the first one does the above instead.
@compute @workgroup_size(16, 16) fn main(@builtin(workgroup_id) tile: vec3u, @builtin(local_invocation_id) id: vec3u, @builtin(local_invocation_index) local: u32, @builtin(num_workgroups) tiles: vec3u) {
  if (tile.z > 0) { return; }
  if (tiles.z > 1) {
    forget_nearest(tile.xy, local, tiles.xy);
    return;
  }
  let own = TILE_START + 1365u * (tile.y * tiles.x + tile.x);
  if (all(tile.xy + id.xy == vec2u(0))) { farthest[0] = f32(tiles.x); }
  let corner = 64u * tile.xy + 4u * id.xy;
  for (var k = 0u; k < 4u; k++) {
    let part = vec2u(k & 1u, k >> 1u);
    let square = 2u * id.xy + part;
    farthest[own + 32u * square.y + square.x] = farthest_pixel(corner + 2u * part);
  }
  // Each size comes from the one before.
  var from_start = own;
  var side = 16u;
  while (side > 0u) {
    storageBarrier();
    let to_start = from_start + 4u * side * side;
    if (all(id.xy < vec2u(side))) {
      let first = from_start + 2u * (2u * side * id.y + id.x);
      farthest[to_start + side * id.y + id.x] = max(max(farthest[first], farthest[first + 1u]), max(farthest[first + 2u * side], farthest[first + 2u * side + 1u]));
    }
    from_start = to_start;
    side = side / 2u;
  }
}
//#end
//#end
