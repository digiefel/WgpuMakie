// Find visible pieces of large plots against `farthest.wgsl`.
// `bits`: visible pieces (Half 0), missing pieces (Half 1; for dense lines, Half 0 preserves thinning bits and Half 1 holds Wave 1 visibility),
// and sums (2 words/group).
// Mirrors the 20-word `selection.draws` layout in `large.jl`.
const TILE_START = 6u;
// For a small enough share of the plot, viewport rejection alone is cheaper.
const OCCLUSION_MIN = 32u;
const DRAW_DISPATCH_X = 0u;
const DRAW_REM = 3u;
const DRAW_WAVE0_GATED_COUNT = 10u;
const DRAW_WAVE1_COUNT = 15u;

//#if FINDS
fn read_farthest(i: u32) -> f32 { return bitcast<f32>(atomicLoad(&farthest[i])); }
//#else
fn read_farthest(i: u32) -> f32 { return farthest[i]; }
//#end
fn tile_columns() -> u32 { return u32(read_farthest(0)); }
fn tile_of(p: vec2f) -> vec2u { return vec2u(scene.corner + clamp(p, vec2f(0), scene.size - 1)) >> vec2u(6); }
fn farthest_at(at: vec2u, k: u32) -> f32 {
  let tile = at >> vec2u(6);
  let place = (at & vec2u(63)) >> vec2u(k);
  let before = (4096u - (4096u >> (2 * k - 2))) / 3;
  return read_farthest(TILE_START + 1365 * (tile.y * tile_columns() + tile.x) + before + (place.y << (6 - k)) + place.x);
}
fn scene_matches() -> bool {
  return read_farthest(3) > 0 &&
    all(abs(vec4f(read_farthest(1), read_farthest(2), read_farthest(3), read_farthest(4)) - vec4f(scene.corner, scene.size)) < vec4f(1));
}
fn adjust_nearest(z: f32) -> f32 {
  //#if UNDER
  return 0.004;
  //#else
  return select(z - 1e-6, bitcast<f32>(bitcast<u32>(z) - 2), has_layers());
  //#end
}
fn covered_cells(a: vec2u, b: vec2u, k: u32, nearest: f32) -> bool {
  for (var y = a.y; y <= b.y; y++) {
    for (var x = a.x; x <= b.x; x++) {
      if (farthest_at(vec2u(x, y) << vec2u(k), k) >= nearest) { return false; }
    }
  }
  return true;
}
fn hidden_rect(low: vec2f, high: vec2f, nearest: f32) -> bool {
  let a = vec2u(scene.corner + low);
  let b = vec2u(scene.corner + high);
  for (var k = 1u; k <= 6; k++) {
    let p = a >> vec2u(k);
    let q = b >> vec2u(k);
    if (all(q - p <= vec2u(3))) { return covered_cells(p, q, k, nearest); }
  }
  if (scene_matches() && read_farthest(5) < nearest) { return true; }
  let p = a >> vec2u(6);
  let q = b >> vec2u(6);
  return (q.x - p.x + 1) * (q.y - p.y + 1) <= 32 && covered_cells(p, q, 6, nearest);
}

fn rect_hidden(lo: vec2f, hi: vec2f, r: vec2f, z: f32, hiz: bool) -> bool {
  let a = lo - r; let b = hi + r;
  if (any(b < vec2f(0)) || any(a > scene.size)) { return true; }
  return hiz && hidden_rect(clamp(a, vec2f(0), scene.size - 1), clamp(b, vec2f(0), scene.size - 1), adjust_nearest(z));
}

var<workgroup> action: u32;
const BUILD = 1u;
const SKIP = 2u;

//#if SCHEDULE
fn worth_testing() -> bool { return schedule[6] != 0; }
//#end
//#if BLOCKS
fn outside_group(box_in: Block, group: u32, use_hiz: bool) -> bool {
  if (box_in.low.x > box_in.high.x) { return true; }
  var box = box_in;
  if (has_next_point()) {
    let np = position_at(min(1024 * (group + 1), position_count() - 1));
    if (is_point(np)) { box.low = min(box.low, np); box.high = max(box.high, np); }
  }
  let shift = select(plot.depth_shift, 0.5 * plot.depth_shift, PIECE_CORNERS == 2);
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
  let gr = group_reach();
  var hiz = use_hiz && arrayLength(&farthest) > TILE_START;
  //#if SCHEDULE
  hiz = hiz && worth_testing();
  //#end
  var nearest = min_z - gr.z;
  if (hiz && has_layers()) { nearest = piece_depth(min(1024 * (group + 1), piece_count()) - 1, min_z, 1, shift); }
  return rect_hidden(low, high, gr.xy + 0.5, nearest, hiz);
}
fn group_action(group: u32, local: u32, use_hiz: bool) -> u32 {
  if (local == 0) {
    let box = blocks[group];
    action = select(select(0u, SKIP, outside_group(box, group, use_hiz)), BUILD, (box.flags & BLOCK_READY) == 0);
  }
  return workgroupUniformLoad(&action);
}
//#if FINDS
//#else
//#if THINNED
//#else
//#if SCHEDULE_RANGE
//#else
var<workgroup> bounds: array<Block, 32>;
fn measure_group(group: u32, local: u32) {
  let range = group_points(1024 * group, min(1024 * (group + 1), piece_count()));
  var box = Block(vec3f(1e38), BLOCK_READY, vec3f(-1e38), 0u);
  for (var i = range.x + local; i < range.y; i += 32) {
    let p = position_at(i);
    if (is_point(p)) { box.low = min(box.low, p); box.high = max(box.high, p); }
  }
  bounds[local] = box;
  workgroupBarrier();
  if (local == 0) {
    for (var i = 1u; i < 32; i++) { box.low = min(box.low, bounds[i].low); box.high = max(box.high, bounds[i].high); }
    blocks[group] = box;
  }
}
//#end
//#end
//#end
//#end

//#if NEAREST
struct Center { at: u32, depth: u32 }
fn center_of(piece: u32) -> Center {
  if (is_out_of_view(piece)) { return Center(0, 0); }
  let corner = corner_of(piece, 0);
  let a = corner.at;
  let b = piece_corner(piece, 3);
  if (!(a.w > 1e-5) || min(corner.pixels.x, corner.pixels.y) * plot.filled < 2) { return Center(0, 0); }
  let place = to_screen(vec4f(0.5 * (a.xy + b.xy), a.zw));
  if (any(place < vec2f(0)) || any(place >= scene.size)) { return Center(0, 0); }
  let sh = select(7u, 6u, scene.px >= 1.5);
  let side = 1u << sh;
  let per = side * side;
  let sub = vec2u(f32(side / 64) * (scene.corner + place));
  let tile = sub >> vec2u(sh);
  let own = sub & vec2u(side - 1);
  let tiles = (arrayLength(&farthest) - (TILE_START + 1)) / (1365 + per);
  return Center(TILE_START + 1365 * tiles + per * (tile.y * tile_columns() + tile.x) + side * own.y + own.x, bitcast<u32>(a.z / a.w));
}
//#end

//#if FINDS
const MIXED = 0x40000000u;
@compute @workgroup_size(64) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  //#if SECOND
  if (all(vec2u(group.x, local) == vec2u(0))) { atomicStore(&farthest[arrayLength(&farthest) - 1], 0u); }
  //#end
  //#if SCHEDULE
  let skip_scheduled = !worth_testing() || group.x >= schedule[0];
  let block = select(group.x + schedule[3], 0u, skip_scheduled);
  //#else
  let block = group.x;
  //#end
  //#if BLOCKS
  if (group_action(block, local, false) == SKIP) { return; }
  //#end
  //#if SCHEDULE
  if (skip_scheduled) { return; }
  //#end
  let first = 16 * (64 * block + local);
  //#if MIXES
  if (atomicLoad(&farthest[arrayLength(&farthest) - 1]) == MIXED) { return; }
  //#end
  for (var piece = first; piece < min(first + 16, piece_count()); piece++) {
    let center = center_of(piece);
    if (center.at == 0 || shows_nothing(color_at(piece))) { continue; }
    //#if SECOND
    atomicStore(&farthest[center.at], MIXED);
    //#else
    //#if MIXES
    let color = color_at(piece + (center.depth - atomicLoad(&farthest[center.at]) + 2) / 4);
    if (any(abs(final_color(color_at(piece)) - final_color(color)) > vec4f(0.03))) { atomicStore(&farthest[arrayLength(&farthest) - 1], MIXED); }
    //#else
    atomicMin(&farthest[center.at], center.depth);
    //#end
    //#end
  }
}
//#else
//#if NEAREST
fn is_covered(piece: u32) -> bool {
  //#if SCHEDULE
  if (!worth_testing()) { return false; }
  //#end
  let c = center_of(piece);
  return c.at > 0 && farthest[arrayLength(&farthest) - 1] == 0 && c.depth > bitcast<u32>(farthest[c.at]) + 2;
}
//#end

//#if DROPS
//#if FIRST
@compute @workgroup_size(1) fn main() {
  if (scene_matches() && read_farthest(5) < 0.004) {
    draws_buf[DRAW_DISPATCH_X] = 0;
    draws_buf[DRAW_WAVE0_GATED_COUNT] = 0;
    draws_buf[DRAW_WAVE1_COUNT] = 0;
  }
}
//#else
@compute @workgroup_size(64) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  let first = 1 + 16 * (64 * group.x + local);
  for (var i = first; i < min(first + 16, 1 + list[0]); i++) {
    if (is_covered(list[i])) { list[i] = DROPPED; }
  }
}
//#end
//#else
fn segment_visible_tiles(a: vec2f, b: vec2f, reach: f32, nearest: f32) -> bool {
  if (scene_matches() && read_farthest(5) < nearest) { return false; }
  let d = b - a;
  let ok = abs(d) > vec2f(1e-6);
  let t0 = select(vec2f(0), (-reach - a) / d, ok);
  let t1 = select(vec2f(1), (scene.size + reach - a) / d, ok);
  let lo = max(max(0, min(t0.x, t1.x)), min(t0.y, t1.y));
  let hi = min(min(1, max(t0.x, t1.x)), max(t0.y, t1.y));
  if (lo > hi) { return false; }
  let p0 = a + lo * d;
  let p1 = a + hi * d;
  let n = max(1u, u32(ceil(max(abs(p1.x - p0.x), abs(p1.y - p0.y)) / 64)));
  var prev = p0;
  for (var s = 1u; s <= n; s++) {
    let cur = mix(p0, p1, f32(s) / f32(n));
    if (!covered_cells(tile_of(min(prev, cur) - reach), tile_of(max(prev, cur) + reach), 6, nearest)) { return true; }
    prev = cur;
  }
  return false;
}

fn is_visible(piece: u32) -> bool {
  if (is_out_of_view(piece)) { return false; }
  //#if NEAREST
  if (is_covered(piece)) { return false; }
  //#end
  let r = vec2f(piece_reach(piece) + 0.5);
  var low = vec2f(1e30); var high = vec2f(-1e30); var nearest = 1e30;
  var p0 = vec2f(0); var p1 = vec2f(0);
  for (var i = 0u; i < PIECE_CORNERS; i++) {
    let c = piece_corner(piece, i);
    if (!(c.w > 1e-5)) { return true; }
    let at = to_screen(c);
    if (i == 0) { p0 = at; } else { p1 = at; }
    low = min(low, at); high = max(high, at); nearest = min(nearest, c.z / c.w);
  }
  if (PIECE_CORNERS == 2 && any(tile_of(high + r) - tile_of(low - r) > vec2u(3))) {
    return !(any(high + r < vec2f(0)) || any(low - r > scene.size)) && segment_visible_tiles(p0, p1, r.x, adjust_nearest(nearest));
  }
  //#if SCHEDULE
  let hiz = worth_testing();
  //#else
  let hiz = true;
  //#end
  return !rect_hidden(low, high, r, nearest, hiz);
}

//#if SCHEDULE_RANGE
// The union with the previous range lets the normal test clear bits for pieces that left view.
var<workgroup> ranges: array<vec2u, 64>;
@compute @workgroup_size(64) fn main(@builtin(local_invocation_index) local: u32) {
  let groups = (piece_count() + 1023) / 1024;
  var span = vec2u(groups, 0);
  for (var block = local; block < groups; block += 64) {
    let box = blocks[block];
    if ((box.flags & BLOCK_READY) == 0 || !outside_group(box, block, false)) {
      span = vec2u(min(span.x, block), block + 1);
    }
  }
  ranges[local] = span;
  workgroupBarrier();
  if (local == 0) {
    for (var i = 1u; i < 64; i++) {
      span = vec2u(min(span.x, ranges[i].x), max(span.y, ranges[i].y));
    }
    let old = min(vec2u(schedule[4], schedule[5]), vec2u(groups));
    let start = min(span.x, select(groups, old.x, old.y > old.x));
    let end = max(span.y, old.y);
    schedule[0] = end - min(start, end);
    schedule[1] = 1;
    schedule[2] = 1;
    schedule[3] = start;
    schedule[4] = span.x;
    schedule[5] = span.y;
    let active = span.y - min(span.x, span.y);
    let wants_depth = active > OCCLUSION_MIN || 2 * active >= groups;
    schedule[6] = u32(wants_depth);
    if (wants_depth) { atomicStore(&hiz_buf[0], atomicLoad(&hiz_buf[3])); }
  }
}
//#else
@compute @workgroup_size(32) fn main(@builtin(workgroup_id) id: vec3u, @builtin(local_invocation_index) local: u32) {
  //#if SCHEDULE
  let group = id.x + schedule[3];
  //#else
  let group = id.x;
  //#end
  let word = 32 * group + local;
  let words = 32 * (arrayLength(&bits) / 66);
  var now = 0u;
  //#if FIRST
  let rem = draws_buf[DRAW_REM];
  if (local == 0) {
    //#if UNDER
    action = select(select(0u, SKIP, scene_matches() && read_farthest(5) < 0.004), BUILD, rem == 0);
    //#else
    action = select(0u, BUILD, rem == 0);
    //#end
  }
  let act = workgroupUniformLoad(&action);
  if (act == BUILD) { return; }
  if (act != SKIP) {
    for (var piece = 32 * word; piece < min(32 * word + 32, rem); piece++) {
      now |= select(0u, 1u, is_visible(piece)) << (piece % 32);
    }
  }
  bits[words + word] = now;
  //#else
  var end = min(32 * word + 32, piece_count());
  //#if BLOCKS
  let step = group_action(group, local, true);
  if (step == BUILD) { measure_group(group, local); }
  if (step == SKIP) { end = 0; }
  //#end
  for (var piece = 32 * word; piece < end; piece++) {
    now |= select(0u, 1u, is_visible(piece)) << (piece % 32);
  }
  //#if TRANSPARENCY
  bits[words + word] = now;
  //#else
  bits[words + word] = now & ~bits[word];
  //#end
  bits[word] = now;
  //#end
}
//#end
//#end
//#end
