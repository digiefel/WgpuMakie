// TRIAL: an order of the pieces that is made once, and a test for groups of 1024 neighbors.
//
// The pieces are cut into slabs of 65,536 that follow each other in the plot. Each slab is sorted along a Z curve, so that every 1024 pieces in a row, a
// group, lie close together on the screen and in the order of drawing. Each frame then tests the boxes of the groups:
//
//     MEASURE, REDUCE     the box of each slab                    ┐
//     COUNT, ADD, PLACE   sort each slab by the Z curve           ┘ when the positions have changed much
//     BOXES               the box and the newest piece of each group, when the positions have changed
//     TEST                which groups are not hidden by the frame so far
//     SUM, LIST           the list of these groups: first those that the frame lacks, then the others
//
// `list` has the number of groups, three numbers for SUM and LIST, the groups to draw, and the order of all pieces.
const SLAB = 65536u;
const BLOCK_SHOWN = 2u;
const TILE_START = 6u;
fn groups_of_all() -> u32 { return (piece_count() + 1023) / 1024; }
fn order_start() -> u32 { return 4 + (arrayLength(&list) - 4) / 1025; }
fn ordered(i: u32) -> u32 { return atomicLoad(&list[order_start() + i]); }

fn spread(v: u32) -> u32 {
  var x = v & 255;
  x = (x | (x << 4)) & 0x0f0f;
  x = (x | (x << 2)) & 0x3333;
  return (x | (x << 1)) & 0x5555;
}
fn key_of(piece: u32) -> u32 {
  let p = position_at(piece);
  if (!is_point(p)) { return 65535; }
  let box = blocks[piece / SLAB * 64];
  let at = vec2u(clamp((p.xy - box.low.xy) / max(box.high.xy - box.low.xy, vec2f(1e-30)), vec2f(0), vec2f(0.9999)) * 256);
  return spread(at.x) | (spread(at.y) << 1);
}

// ## The test, as in `hidden.wgsl`
fn farthest_at(at: vec2u, k: u32) -> f32 {
  let tile = at >> vec2u(6);
  let place = (at & vec2u(63)) >> vec2u(k);
  let before = (4096u - (4096u >> (2 * k - 2))) / 3;
  return farthest[TILE_START + 1365 * (tile.y * u32(farthest[0]) + tile.x) + before + (place.y << (6 - k)) + place.x];
}
fn is_hidden(low: vec2f, high: vec2f, nearest: f32) -> bool {
  if (any(high < vec2f(0)) || any(low > scene.size)) { return true; }
  let a = vec2u(scene.corner + clamp(low, vec2f(0), scene.size - 1));
  let b = vec2u(scene.corner + clamp(high, vec2f(0), scene.size - 1));
  for (var k = 1u; k <= 6; k++) {
    let p = a >> vec2u(k);
    let q = b >> vec2u(k);
    if (k < 6 && any(q - p > vec2u(23))) { continue; }
    for (var y = p.y; y <= q.y; y++) {
      for (var x = p.x; x <= q.x; x++) {
        if (farthest_at(vec2u(x, y) << vec2u(k), k) >= nearest) { return false; }
      }
    }
    return true;
  }
  return false;
}
fn is_group_hidden(box: Block) -> bool {
  if (box.low.x > box.high.x) { return true; }
  let shift = plot.depth_shift;
  var low = vec2f(1e30);
  var high = vec2f(-1e30);
  var min_z = 1e30;
  for (var i = 0u; i < 8; i++) {
    let at = to_clip(select(box.low, box.high, vec3<bool>((i & 1) != 0, (i & 2) != 0, (i & 4) != 0)));
    if (!(at.w > 1e-5)) { return false; }
    let px = to_screen(at);
    low = min(low, px);
    high = max(high, px);
    min_z = min(min_z, picture_depth(at.z, at.w, shift) / at.w);
  }
  let reach = group_reach();
  var nearest = min_z - reach.z - 1e-6;
  if (has_layers()) { nearest = bitcast<f32>(bitcast<u32>(piece_depth(box.extra, min_z, 1, shift)) - 2); }
  return is_hidden(low - reach.xy - 0.5, high + reach.xy + 0.5, nearest);
}

//#if FIRST
//#if SECOND
//#if THIRD
// SUM
@compute @workgroup_size(1) fn main() {
  let missing = atomicLoad(&list[1]);
  let others = atomicLoad(&list[2]);
  atomicStore(&list[0], order_start());
  atomicStore(&list[1], 0);
  atomicStore(&list[2], 0);
  atomicStore(&list[3], missing);
  draws_buf[1] = 1024 * (missing + others);
  draws_buf[6] = 1024 * missing;
}
//#else
// ADD: where the pieces of each key begin in their slab.
var<workgroup> shares: array<u32, 64>;
@compute @workgroup_size(64) fn main(@builtin(workgroup_id) id: vec3u, @builtin(local_invocation_index) local: u32) {
  let first = SLAB * id.x + 1024 * local;
  var sum = 0u;
  for (var i = first; i < first + 1024; i++) { sum += atomicLoad(&bits[i]); }
  shares[local] = sum;
  workgroupBarrier();
  sum = 0;
  for (var i = 0u; i < local; i++) { sum += shares[i]; }
  for (var i = first; i < first + 1024; i++) { sum += atomicExchange(&bits[i], sum); }
}
//#end
//#else
//#if THIRD
// PLACE
@compute @workgroup_size(64) fn main(@builtin(workgroup_id) id: vec3u, @builtin(local_invocation_index) local: u32) {
  for (var piece = 1024 * id.x + local; piece < 1024 * (id.x + 1); piece += 64) {
    if (piece >= piece_count()) { atomicStore(&list[order_start() + piece], DROPPED); continue; }
    let slab = piece / SLAB * SLAB;
    atomicStore(&list[order_start() + slab + atomicAdd(&bits[slab + key_of(piece)], 1)], piece);
  }
}
//#else
// MEASURE
var<workgroup> bounds: array<Block, 32>;
@compute @workgroup_size(32) fn main(@builtin(workgroup_id) id: vec3u, @builtin(local_invocation_index) local: u32) {
  var box = Block(vec3f(1e38), 0u, vec3f(-1e38), 0u);
  for (var i = 1024 * id.x + local; i < min(1024 * (id.x + 1), piece_count()); i += 32) {
    let p = position_at(i);
    if (is_point(p)) { box.low = min(box.low, p); box.high = max(box.high, p); }
  }
  bounds[local] = box;
  workgroupBarrier();
  if (local == 0) {
    for (var i = 1u; i < 32; i++) { box.low = min(box.low, bounds[i].low); box.high = max(box.high, bounds[i].high); }
    blocks[id.x].low = box.low;
    blocks[id.x].high = box.high;
  }
}
//#end
//#end
//#else
//#if SECOND
//#if THIRD
// BOXES
var<workgroup> bounds: array<Block, 32>;
@compute @workgroup_size(32) fn main(@builtin(workgroup_id) id: vec3u, @builtin(local_invocation_index) local: u32) {
  var box = Block(vec3f(1e38), 0u, vec3f(-1e38), 0u);
  for (var i = local; i < 1024; i += 32) {
    let piece = ordered(1024 * id.x + i);
    if (piece == DROPPED) { continue; }
    let p = position_at(piece);
    if (is_point(p)) { box.low = min(box.low, p); box.high = max(box.high, p); box.extra = max(box.extra, piece); }
  }
  bounds[local] = box;
  workgroupBarrier();
  if (local == 0) {
    for (var i = 1u; i < 32; i++) {
      box.low = min(box.low, bounds[i].low);
      box.high = max(box.high, bounds[i].high);
      box.extra = max(box.extra, bounds[i].extra);
    }
    box.flags = blocks[id.x].flags;
    blocks[id.x] = box;
  }
}
//#else
// REDUCE
@compute @workgroup_size(1) fn main(@builtin(workgroup_id) id: vec3u) {
  let first = 64 * id.x;
  var box = blocks[first];
  for (var i = first + 1; i < min(first + 64, groups_of_all()); i++) { box.low = min(box.low, blocks[i].low); box.high = max(box.high, blocks[i].high); }
  blocks[first] = box;
}
//#end
//#else
//#if THIRD
// COUNT
@compute @workgroup_size(64) fn main(@builtin(workgroup_id) id: vec3u, @builtin(local_invocation_index) local: u32) {
  for (var piece = 1024 * id.x + local; piece < min(1024 * (id.x + 1), piece_count()); piece += 64) {
    atomicAdd(&bits[piece / SLAB * SLAB + key_of(piece)], 1);
  }
}
//#else
@compute @workgroup_size(64) fn main(@builtin(global_invocation_id) id: vec3u) {
  if (id.x >= groups_of_all()) { return; }
  // The newest groups come first, so that the graphics card skips what they hide.
  let group = groups_of_all() - 1 - id.x;
  //#if DOWN
  // LIST
  let shown = blocks[group].flags;
  if (shown == 0) { return; }
  if (shown == 3) { atomicStore(&list[4 + atomicAdd(&list[1], 1)], group); }
  else { atomicStore(&list[4 + atomicLoad(&list[3]) + atomicAdd(&list[2], 1)], group); }
  blocks[group].flags = BLOCK_SHOWN;
  //#else
  // TEST: 3 is a group that the frame lacks, 2 one that it has already.
  let had = blocks[group].flags != 0;
  if (is_group_hidden(blocks[group])) { blocks[group].flags = 0; return; }
  atomicAdd(&list[select(1u, 2u, had)], 1);
  blocks[group].flags = select(3u, BLOCK_SHOWN, had);
  //#end
}
//#end
//#end
//#end
