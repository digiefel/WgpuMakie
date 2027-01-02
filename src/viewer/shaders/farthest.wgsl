// How far the picture is at each place, for `hidden.wgsl`:
//   - Depth mode: max depth in a square (2..64 px tiles, plus 1x1 scene-aligned max).
//   - `UNDER` mode: max remaining transmittance max(1 - alpha, 0) (0 once alpha >= 254/255).
//
// Layout: 0: tile_columns, 1..4: scene rect (sx, sy, sw, sh), 5: 1x1 scene max,
//         6..: 1365 values per 64x64 tile, optional nearest-place array, end - 1: MIXED flag.
const TILE_START = 6u;

//#if UNDER
@group(0) @binding(0) var plots: texture_2d<f32>;
//#else
//#if SAMPLES
@group(0) @binding(0) var depths: texture_depth_multisampled_2d;
//#else
@group(0) @binding(0) var depths: texture_depth_2d;
//#end
//#end
@group(0) @binding(1) var<storage, read_write> farthest: array<atomic<u32>>;

fn rf(i: u32) -> f32 { return bitcast<f32>(atomicLoad(&farthest[i])); }
fn wf(i: u32, v: f32) { atomicStore(&farthest[i], bitcast<u32>(v)); }

fn tile_grid() -> vec2u {
  //#if UNDER
  let dims = textureDimensions(plots);
  //#else
  let dims = textureDimensions(depths);
  //#end
  return (dims + vec2u(63)) >> vec2u(6);
}

fn value_at(at: vec2u) -> f32 {
  //#if GROUPS
  // The plot shows nothing outside of its scene.
  if (any(vec2f(at) < vec2f(rf(1), rf(2))) || any(vec2f(at) >= vec2f(rf(1) + rf(3), rf(2) + rf(4)))) { return 0; }
  //#end
  //#if UNDER
  if (any(at >= textureDimensions(plots))) { return 1; }
  let a = textureLoad(plots, at, 0).a;
  return select(max(1 - a, 0), 0, a >= 254.0 / 255);
  //#else
  if (any(at >= textureDimensions(depths))) { return 0; }
  let d = textureLoad(depths, at, 0);
  //#if SAMPLES
  return max(max(d, textureLoad(depths, at, 1)), max(textureLoad(depths, at, 2), textureLoad(depths, at, 3)));
  //#else
  return d;
  //#end
  //#end
}

//#if SECOND
fn forget_nearest(tile: vec2u, local: u32, tiles: vec2u) {
  let n = tiles.x * tiles.y;
  let total_per = (arrayLength(&farthest) - (TILE_START + 1)) / n;
  if (total_per <= 1365) { return; }
  let each = (total_per - 1365) / 256;
  let first = TILE_START + 1365 * n + each * (256 * (tile.y * tiles.x + tile.x) + local);
  for (var i = first; i < first + each; i++) { atomicStore(&farthest[i], 0x40000000u); }
  if (all(tile == vec2u(0)) && local == 0) {
    wf(0, f32(tiles.x));
    atomicStore(&farthest[arrayLength(&farthest) - 1], 0u);
  }
}

@compute @workgroup_size(16, 16) fn main(@builtin(workgroup_id) tile: vec3u, @builtin(local_invocation_index) local: u32) {
  forget_nearest(tile.xy, local, tile_grid());
}
//#else
var<workgroup> wg_max: atomic<u32>;
@compute @workgroup_size(16, 16) fn main(@builtin(workgroup_id) tile: vec3u, @builtin(local_invocation_id) id: vec3u, @builtin(local_invocation_index) local: u32) {
  let tiles = tile_grid();
  if (local == 0) { atomicStore(&wg_max, 0u); }
  workgroupBarrier();
  let own = TILE_START + 1365 * (tile.y * tiles.x + tile.x);
  if (all(tile.xy + id.xy == vec2u(0))) { wf(0, f32(tiles.x)); }
  let s0 = vec2f(rf(1), rf(2));
  let sw = rf(3);
  let s1 = s0 + vec2f(sw, rf(4));
  let corner = 64 * tile.xy + 4 * id.xy;
  var my_max = 0.0;
  for (var k = 0u; k < 4; k++) {
    let p = vec2u(k & 1, k >> 1);
    let sq = 2 * id.xy + p;
    let at = corner + 2 * p;
    var sq_m = 0.0;
    for (var j = 0u; j < 4; j++) {
      let q = at + vec2u(j & 1, j >> 1);
      let v = value_at(q);
      sq_m = max(sq_m, v);
      if (sw > 0 && all(vec2f(q) >= s0) && all(vec2f(q) < s1)) { my_max = max(my_max, v); }
    }
    wf(own + 32 * sq.y + sq.x, sq_m);
  }
  atomicMax(&wg_max, bitcast<u32>(my_max));
  var from_start = own;
  var side = 16u;
  while (side > 0) {
    storageBarrier();
    let to_start = from_start + 4 * side * side;
    if (all(id.xy < vec2u(side))) {
      let f = from_start + 2 * (2 * side * id.y + id.x);
      wf(to_start + side * id.y + id.x, max(max(rf(f), rf(f + 1)), max(rf(f + 2 * side), rf(f + 2 * side + 1))));
    }
    from_start = to_start;
    side /= 2;
  }
  workgroupBarrier();
  if (local == 0) { atomicMax(&farthest[5], atomicLoad(&wg_max)); }
}
//#end
