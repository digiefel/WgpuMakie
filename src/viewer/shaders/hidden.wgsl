// Find the pieces of a large plot that something nearer hides whole. This follows the shader of the plot, whose `piece_corner` says where
// the corners of a piece are, `piece_reach` how many pixels it goes beyond them, `is_out_of_view` whether it surely lies outside of the scene,
// and `center_at` its screen center for nearest-piece deduplication. `large.jl` explains when this runs.
//
// `bits` has a bit for each piece that is visible, then a bit for each one that is *missing*, which is visible and was not drawn yet, and
// then what `lists.wgsl` needs (plus 1 frame_id word per group for streaming `cull_scatter`). `farthest` is that of `farthest.wgsl`.
const TILE_START = 278u;

//#if FINDS
fn read_farthest(i: u32) -> f32 { return bitcast<f32>(atomicLoad(&farthest[i])); }
//#else
fn read_farthest(i: u32) -> f32 { return farthest[i]; }
//#end
fn tile_columns() -> u32 { return u32(read_farthest(0u)); }

// The largest value in the square of 2^k pixels, from k = 1 to 6, that has the pixel `at`.
fn farthest_at(at: vec2u, k: u32) -> f32 {
  let tile = at >> vec2u(6);
  let place = (at & vec2u(63)) >> vec2u(k);
  // The larger squares of a tile come after the smaller ones: 1024, 256, 64, ... of them.
  let before = (4096u - (4096u >> (2u * k - 2u))) / 3u;
  return read_farthest(TILE_START + 1365u * (tile.y * tile_columns() + tile.x) + before + (place.y << (6u - k)) + place.x);
}
fn scene_matches() -> bool {
  return read_farthest(3u) > 0.0 &&
    abs(read_farthest(1u) - scene.corner.x) < 1.0 &&
    abs(read_farthest(2u) - scene.corner.y) < 1.0 &&
    abs(read_farthest(3u) - scene.size.x) < 1.0 &&
    abs(read_farthest(4u) - scene.size.y) < 1.0;
}
fn coarse_hidden(low_px: vec2f, high_px: vec2f, nearest: f32) -> bool {
  if (!scene_matches()) { return false; }
  if (read_farthest(277u) < nearest) { return true; }
  let c0 = vec2u(clamp(floor(low_px / scene.size * 16.0), vec2f(0.0), vec2f(15.0)));
  let c1 = vec2u(clamp(floor(high_px / scene.size * 16.0), vec2f(0.0), vec2f(15.0)));
  if (all(c1 - c0 <= vec2u(3u))) {
    for (var y = c0.y; y <= c1.y; y++) {
      for (var x = c0.x; x <= c1.x; x++) {
        if (read_farthest(5u + 16u * y + x) >= nearest) { return false; }
      }
    }
    return true;
  }
  let g0 = c0 >> vec2u(2);
  let g1 = c1 >> vec2u(2);
  for (var y = g0.y; y <= g1.y; y++) {
    for (var x = g0.x; x <= g1.x; x++) {
      if (read_farthest(261u + 4u * y + x) >= nearest) { return false; }
    }
  }
  return true;
}

//#if BLOCKS
// Unified 32-byte block shared across thinning, limits, lines, and markers.
struct Block { low: vec3f, flags: u32, high: vec3f, extra: u32 }
const BLOCK_READY = 1u;
const BUILD = 1u;
const SKIP = 2u;
var<workgroup> action: u32;
fn outside_group(box_in: Block, group: u32, use_hiz: bool) -> bool {
  if (box_in.low.x > box_in.high.x) { return true; }
  var box = box_in;
  if (has_next_point()) {
    let next_p = position_at(min(1024u * (group + 1u), position_count() - 1u));
    if (is_point(next_p)) { box.low = min(box.low, next_p); box.high = max(box.high, next_p); }
  }
  let shift = select(plot.depth_shift, 0.5 * plot.depth_shift, PIECE_CORNERS == 2u);
  let edge = 1 + 2 * group_reach() / scene.size;
  var beyond = vec4f(1e38);
  var low_px = vec2f(1e30);
  var high_px = vec2f(-1e30);
  var min_z = 1e30;
  for (var i = 0u; i < 8u; i++) {
    let at = to_clip(select(box.low, box.high, vec3<bool>((i & 1u) != 0u, (i & 2u) != 0u, (i & 4u) != 0u)));
    // A box that crosses the eye plane needs individual tests.
    if (!(at.w > 1e-5)) { return false; }
    beyond = min(beyond, vec4f(at.xy - at.w * edge, -at.xy - at.w * edge));
    let px = (vec2f(0.5, -0.5) * at.xy / at.w + 0.5) * scene.size;
    low_px = min(low_px, px);
    high_px = max(high_px, px);
    min_z = min(min_z, picture_depth(at.z, at.w, shift) / at.w);
  }
  if (any(beyond > vec4f(0))) { return true; }
  if (use_hiz && arrayLength(&farthest) > TILE_START) {
    let reach = group_reach() + 0.5;
    low_px = clamp(low_px - reach, vec2f(0), scene.size - 1);
    high_px = clamp(high_px + reach, vec2f(0), scene.size - 1);
    //#if UNDER
    let nearest = 0.004;
    //#else
    var nearest = min_z - group_depth_reach();
    if (has_layers()) {
      let last_piece = min(1024u * (group + 1u), piece_count()) - 1u;
      nearest = piece_depth(last_piece, min_z, 1.0, shift);
    }
    nearest = select(nearest - 1e-6, bitcast<f32>(bitcast<u32>(nearest) - 2u), has_layers());
    //#end
    let first = vec2u(scene.corner + low_px);
    let last = vec2u(scene.corner + high_px);
    var k = 1u;
    while (k < 6u && any((last >> vec2u(k)) - (first >> vec2u(k)) > vec2u(3u))) { k++; }
    if (all((last >> vec2u(k)) - (first >> vec2u(k)) <= vec2u(3u))) {
      for (var y = first.y >> k; y <= last.y >> k; y++) {
        for (var x = first.x >> k; x <= last.x >> k; x++) {
          if (farthest_at(vec2u(x, y) << vec2u(k), k) >= nearest) { return false; }
        }
      }
      return true;
    }
    return coarse_hidden(low_px, high_px, nearest);
  }
  return false;
}
//#if DROPS
//#else
fn group_action(group: u32, local: u32, use_hiz: bool) -> u32 {
  if (local == 0u) {
    let box = blocks[group];
    if ((box.flags & BLOCK_READY) == 0u) { action = BUILD; }
    else { action = select(0u, SKIP, outside_group(box, group, use_hiz)); }
  }
  return workgroupUniformLoad(&action);
}
//#end

//#if FINDS
//#else
//#if DROPS
//#else
//#if THINNED
//#else
var<workgroup> bounds: array<Block, 32>;
fn measure_group(group: u32, local: u32) {
  let range = group_points(1024u * group, min(1024u * (group + 1u), piece_count()));
  var box = Block(vec3f(1e38), BLOCK_READY, vec3f(-1e38), 0u);
  for (var i = range.x + local; i < range.y; i += 32u) {
    let p = position_at(i);
    if (is_point(p)) { box.low = min(box.low, p); box.high = max(box.high, p); }
  }
  bounds[local] = box;
  workgroupBarrier();
  if (local == 0u) {
    for (var i = 1u; i < 32u; i++) {
      box.low = min(box.low, bounds[i].low);
      box.high = max(box.high, bounds[i].high);
    }
    blocks[group] = box;
  }
}
//#end
//#end
//#end
//#end

//#if NEAREST
// Of the markers or short line segments whose centers lie in one place (half a CSS pixel on Retina 2x, quarter pixel at 1x), only the nearest one is drawn.
struct Center { at: u32, depth: u32 }
fn center_of(piece: u32) -> Center {
  let info = center_at(piece);
  if (info.w == 0) { return Center(0, 0); }
  let place = info.xy;
  if (any(place < vec2f(0)) || any(place >= scene.size)) { return Center(0, 0); }
  let is_retina = scene.px >= 1.5;
  let sub = vec2u(select(2.0, 1.0, is_retina) * (scene.corner + place));
  let shift = select(7u, 6u, is_retina);
  let side = select(128u, 64u, is_retina);
  let per_tile = side * side;
  let columns = tile_columns();
  let tile = sub >> vec2u(shift);
  let own = sub & vec2u(side - 1u);
  let tiles = (arrayLength(&farthest) - (TILE_START + 1u)) / (1365u + per_tile);
  return Center(TILE_START + 1365u * tiles + per_tile * (tile.y * columns + tile.x) + side * own.y + own.x, bitcast<u32>(info.z));
}
//#end

//#if FINDS
// The bits of the number 2.
const MIXED = 0x40000000u;

//#if FIRST
// Dense-line nearest short-segment pass: uses block-level Hi-Z and pixel-level Hi-Z before atomicMin.
@compute @workgroup_size(64) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  let rem = draws_buf[21];
  let is_raw = (list[0] & 0x80000000u) != 0u;
  if (local == 0u) {
    if (rem == 0u) {
      action = SKIP;
    } else if (is_raw) {
      let box = blocks[group.x];
      action = select(0u, SKIP, (box.flags & BLOCK_READY) != 0u && outside_group(box, group.x, true));
    } else {
      action = 0u;
    }
  }
  if (workgroupUniformLoad(&action) == SKIP) { return; }
  let first = 16u * (64u * group.x + local);
  let is_retina = scene.px >= 1.5;
  let shift = select(7u, 6u, is_retina);
  let side = select(128u, 64u, is_retina);
  let per_tile = side * side;
  let columns = tile_columns();
  let tiles = (arrayLength(&farthest) - (TILE_START + 1u)) / (1365u + per_tile);
  for (var piece = first; piece < min(first + 16u, rem); piece++) {
    let p0 = point_number(piece);
    let p1 = point_number(piece + 1u);
    if (EACH_COLOR && shows_nothing(color_at(p0)) && shows_nothing(color_at(p1))) { continue; }
    let info = center_at(piece);
    if (info.w == 0) { continue; }
    let place = info.xy;
    if (any(place < vec2f(0)) || any(place >= scene.size)) { continue; }
    let nearest = select(info.z - 1e-6, bitcast<f32>(bitcast<u32>(info.z) - 2u), has_layers());
    if (farthest_at(vec2u(scene.corner + place), 1u) < nearest) { continue; }
    let sub = vec2u(select(2.0, 1.0, is_retina) * (scene.corner + place));
    let tile = sub >> vec2u(shift);
    let own = sub & vec2u(side - 1u);
    let cell = TILE_START + 1365u * tiles + per_tile * (tile.y * columns + tile.x) + side * own.y + own.x;
    atomicMin(&farthest[cell], bitcast<u32>(info.z));
  }
}
//#else
@compute @workgroup_size(64) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  //#if BLOCKS
  //#if LISTED
  let real_group = select(dispatch_buf[4u + group.x], group.x, (dispatch_buf[3] & 0x80000000u) != 0u);
  //#else
  let real_group = group.x;
  //#end
  if (group_action(real_group, local, false) == SKIP) { return; }
  let first = 16u * (64u * real_group + local);
  //#else
  let first = 16u * (64u * group.x + local);
  //#end
  //#if MIXES
  if (atomicLoad(&farthest[arrayLength(&farthest) - 1]) == MIXED) { return; }
  //#end
  for (var piece = first; piece < min(first + 16u, piece_count()); piece++) {
    let center = center_of(piece);
    if (center.at == 0 || shows_nothing(color_at(piece))) { continue; }
    //#if MIXES
    let nearest = atomicLoad(&farthest[center.at]);
    let color = color_at(piece + (center.depth - nearest + 2) / 4);
    if (any(abs(final_color(color_at(piece)) - final_color(color)) > vec4f(0.03))) { atomicStore(&farthest[arrayLength(&farthest) - 1], MIXED); }
    //#else
    atomicMin(&farthest[center.at], center.depth);
    //#end
  }
}
//#end
//#else
//#if NEAREST
fn is_covered(piece: u32) -> bool {
  let center = center_of(piece);
  return center.at > 0 && farthest[arrayLength(&farthest) - 1] == 0 && center.depth > bitcast<u32>(farthest[center.at]) + 2;
}
//#end

//#if DROPS
//#if FIRST
//#if UNDER
// 1-thread gate for subsequent dense 2D lines inside `draw_round!`: if the scene is already fully opaque, skip Wave 0 Slot 1 & Wave 1.
@compute @workgroup_size(1) fn main() {
  if (scene_matches() && read_farthest(277u) < 0.004) {
    draws_buf[6] = 0u;
    draws_buf[11] = 0u;
    draws_buf[16] = 0u;
    draws_buf[24] = 0u;
    dispatch_buf[0] = 0u;
  }
}
//#else
// Streaming single-workgroup block culler for large scatter plots.
// Streams ALL visible block indices into `dispatch_buf[4..4+found-1]` (zero 16-block cliff).
// If <= 16 blocks overlap the frustum, also takes the direct-draw fast path (skipping Hi-Z & TESTS).
var<workgroup> found_count: atomic<u32>;
var<workgroup> unbuilt_flag: atomic<u32>;
@compute @workgroup_size(64) fn main(@builtin(local_invocation_index) local: u32) {
  let groups = arrayLength(&blocks);
  if (local == 0u) {
    atomicStore(&found_count, 0u);
    atomicStore(&unbuilt_flag, 0u);
  }
  workgroupBarrier();
  for (var g = local; g < groups; g += 64u) {
    let box = blocks[g];
    if ((box.flags & BLOCK_READY) == 0u) {
      atomicStore(&unbuilt_flag, 1u);
    } else if (!outside_group(box, g, false)) {
      let slot = atomicAdd(&found_count, 1u);
      dispatch_buf[4u + slot] = g;
    }
  }
  workgroupBarrier();
  if (local == 0u) {
    let found = atomicLoad(&found_count);
    let unbuilt = atomicLoad(&unbuilt_flag) != 0u;
    let was_direct = (list[0] & 0x80000000u) != 0u;
    var cur_frame = (dispatch_buf[3] & 0x7fffffffu) + 1u;
    if (cur_frame < 2u) { cur_frame = 2u; }
    if (unbuilt) {
      if (was_direct) {
        list[0] = 0u;
        draws_buf[1] = 0u;
      }
      dispatch_buf[0] = groups;
      dispatch_buf[1] = 1u;
      dispatch_buf[2] = 1u;
      dispatch_buf[3] = 0x80000000u | (cur_frame + 1u);
      hiz_buf[0] = hiz_buf[3];
      //#if NEAREST
      near_buf[0] = near_buf[3];
      //#end
    } else if (found <= 12u || (was_direct && found <= 16u)) {
      list[0] = 0x80000000u | found;
      for (var k = 0u; k < found; k++) { list[1u + k] = dispatch_buf[4u + k]; }
      draws_buf[1] = 1024u * found;
      draws_buf[6] = 0u;
      dispatch_buf[0] = 0u;
      dispatch_buf[1] = 1u;
      dispatch_buf[2] = 1u;
      dispatch_buf[3] = cur_frame + 1u;
    } else {
      if (was_direct) {
        list[0] = 0u;
        draws_buf[1] = 0u;
        cur_frame += 1u;
      }
      dispatch_buf[0] = found;
      dispatch_buf[1] = 1u;
      dispatch_buf[2] = 1u;
      dispatch_buf[3] = cur_frame;
      hiz_buf[0] = hiz_buf[3];
      //#if NEAREST
      near_buf[0] = near_buf[3];
      //#end
    }
  }
}
//#end
//#else
// Drop the markers of the last frame that are no longer the nearest in their places. Each invocation looks at 16 of them.
@compute @workgroup_size(64) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  let count = list[0];
  if ((count & 0x80000000u) != 0u) { return; }
  let first = 1 + 16 * (64 * group.x + local);
  for (var i = first; i < min(first + 16, 1 + count); i++) {
    if (is_covered(list[i])) { list[i] = DROPPED; }
  }
}
//#end
//#else
fn segment_visible_tiles(a_in: vec2f, b_in: vec2f, reach: f32, nearest: f32) -> bool {
  if (!scene_matches()) { return true; }
  if (read_farthest(277u) < nearest) { return false; }
  let lo_b = vec2f(-reach);
  let hi_b = scene.size + vec2f(reach);
  let d = b_in - a_in;
  var t0 = 0.0;
  var t1 = 1.0;
  if (abs(d.x) > 1e-6) {
    let tx0 = (lo_b.x - a_in.x) / d.x;
    let tx1 = (hi_b.x - a_in.x) / d.x;
    t0 = max(t0, min(tx0, tx1));
    t1 = min(t1, max(tx0, tx1));
  } else if (a_in.x < lo_b.x || a_in.x > hi_b.x) {
    return false;
  }
  if (abs(d.y) > 1e-6) {
    let ty0 = (lo_b.y - a_in.y) / d.y;
    let ty1 = (hi_b.y - a_in.y) / d.y;
    t0 = max(t0, min(ty0, ty1));
    t1 = min(t1, max(ty0, ty1));
  } else if (a_in.y < lo_b.y || a_in.y > hi_b.y) {
    return false;
  }
  if (t0 > t1) { return false; }
  let p0 = scene.corner + a_in + t0 * d;
  let p1 = scene.corner + a_in + t1 * d;
  let sc_min = scene.corner;
  let sc_max = scene.corner + scene.size - vec2f(1.0);
  let steep = abs(p1.y - p0.y) > abs(p1.x - p0.x);
  var c0 = select(p0.x, p0.y, steep);
  var c1 = select(p1.x, p1.y, steep);
  var v0 = select(p0.y, p0.x, steep);
  var v1 = select(p1.y, p1.x, steep);
  if (c0 > c1) {
    let tc = c0; c0 = c1; c1 = tc;
    let tv = v0; v0 = v1; v1 = tv;
  }
  let b_min_c = select(sc_min.x, sc_min.y, steep);
  let b_max_c = select(sc_max.x, sc_max.y, steep);
  let b_min_v = select(sc_min.y, sc_min.x, steep);
  let b_max_v = select(sc_max.y, sc_max.x, steep);
  let dc = c1 - c0;
  let dv = v1 - v0;
  let slope = select(0.0, dv / dc, dc > 1e-6);
  let tile_min = u32(max(floor((c0 - reach) / 64.0), floor(b_min_c / 64.0)));
  let tile_max = u32(min(floor((c1 + reach) / 64.0), floor(b_max_c / 64.0)));
  let v_tile_min_b = u32(max(floor(b_min_v / 64.0), 0.0));
  let v_tile_max_b = u32(max(floor(b_max_v / 64.0), 0.0));
  for (var ti = tile_min; ti <= tile_max; ti++) {
    let xc0 = clamp(f32(ti * 64u) - reach, c0, c1);
    let xc1 = clamp(f32((ti + 1u) * 64u) + reach, c0, c1);
    let y_at0 = v0 + (xc0 - c0) * slope;
    let y_at1 = v0 + (xc1 - c0) * slope;
    let y_lo = clamp(min(y_at0, y_at1) - reach, b_min_v, b_max_v);
    let y_hi = clamp(max(y_at0, y_at1) + reach, b_min_v, b_max_v);
    let vj0 = max(u32(max(floor(y_lo / 64.0), 0.0)), v_tile_min_b);
    let vj1 = min(u32(max(floor(y_hi / 64.0), 0.0)), v_tile_max_b);
    for (var vj = vj0; vj <= vj1; vj++) {
      let tile = select(vec2u(ti, vj), vec2u(vj, ti), steep);
      if (farthest_at(tile << vec2u(6u), 6u) >= nearest) { return true; }
    }
  }
  return false;
}

fn is_visible(piece: u32) -> bool {
  if (is_out_of_view(piece)) { return false; }
  //#if NEAREST
  if (is_covered(piece)) { return false; }
  //#end
  var low = vec2f(1e30);
  var high = vec2f(-1e30);
  var nearest = 1e30;
  var p0_px = vec2f(0.0);
  var p1_px = vec2f(0.0);
  for (var i = 0u; i < PIECE_CORNERS; i++) {
    let corner = piece_corner(piece, i);
    if (!(corner.w > 1e-5)) { return true; }
    let at = (vec2f(0.5, -0.5) * corner.xy / corner.w + 0.5) * scene.size;
    if (i == 0u) { p0_px = at; } else { p1_px = at; }
    low = min(low, at);
    high = max(high, at);
    nearest = min(nearest, corner.z / corner.w);
  }
  let reach = piece_reach(piece) + 0.5;
  low -= reach;
  high += reach;
  if (any(high < vec2f(0)) || any(low > scene.size)) { return false; }
  low = clamp(low, vec2f(0), scene.size - 1);
  high = clamp(high, vec2f(0), scene.size - 1);
  //#if UNDER
  nearest = 0.004;
  //#else
  nearest = select(nearest - 1e-6, bitcast<f32>(bitcast<u32>(nearest) - 2), has_layers());
  //#end
  let first = vec2u(scene.corner + low);
  let last = vec2u(scene.corner + high);
  var k = 1u;
  while (k < 6u && any((last >> vec2u(k)) - (first >> vec2u(k)) > vec2u(3u))) { k++; }
  if (all((last >> vec2u(k)) - (first >> vec2u(k)) <= vec2u(3u))) {
    for (var y = first.y >> k; y <= last.y >> k; y++) {
      for (var x = first.x >> k; x <= last.x >> k; x++) {
        if (farthest_at(vec2u(x, y) << vec2u(k), k) >= nearest) { return true; }
      }
    }
    return false;
  }
  if (PIECE_CORNERS == 2u) { return segment_visible_tiles(p0_px, p1_px, reach, nearest); }
  return !coarse_hidden(low, high, nearest);
}

//#if BLOCKS
//#if LISTED
var<workgroup> prev_active: u32;
//#end
//#end

// Each invocation tests 32 pieces.
@compute @workgroup_size(32) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  //#if FIRST
  // Dense-line visibility test (Case A thinned or Case B raw): writes bits directly.
  let rem = draws_buf[21];
  let is_raw = (list[0] & 0x80000000u) != 0u;
  if (local == 0u) {
    if (rem == 0u) {
      action = BUILD;
    } else if (is_raw) {
      let box = blocks[group.x];
      action = select(0u, SKIP, (box.flags & BLOCK_READY) != 0u && outside_group(box, group.x, true));
    } else {
      //#if UNDER
      action = select(0u, SKIP, scene_matches() && read_farthest(277u) < 0.004);
      //#else
      action = 0u;
      //#end
    }
  }
  let act = workgroupUniformLoad(&action);
  if (act == BUILD) { return; }
  let skip_group = act == SKIP;
  let word = 32u * group.x + local;
  var now = 0u;
  let end = select(min(32u * word + 32u, rem), 0u, skip_group);
  for (var piece = 32u * word; piece < end; piece++) {
    now |= select(0u, 1u, is_visible(piece)) << (piece % 32u);
  }
  bits[word] = now;
  //#else
  //#if BLOCKS
  //#if LISTED
  let total_groups = arrayLength(&bits) / 67u;
  let full = (dispatch_buf[3] & 0x80000000u) != 0u;
  let cur_frame = dispatch_buf[3] & 0x7fffffffu;
  let real_group = select(dispatch_buf[4u + group.x], group.x, full);
  //#else
  let total_groups = arrayLength(&bits) / 66u;
  let real_group = group.x;
  //#end
  //#else
  let total_groups = arrayLength(&bits) / 66u;
  let real_group = group.x;
  //#end
  let word = 32u * real_group + local;
  let words = 32u * total_groups;
  var now = 0u;
  var end = min(32u * word + 32u, piece_count());
  //#if BLOCKS
  let step = group_action(real_group, local, true);
  if (step == BUILD) { measure_group(real_group, local); }
  if (step == SKIP) { end = 0u; }
  //#end
  for (var piece = 32u * word; piece < end; piece++) {
    now |= select(0u, 1u, is_visible(piece)) << (piece % 32u);
  }
  //#if BLOCKS
  //#if LISTED
  if (local == 0u) {
    let fid = bits[66u * total_groups + real_group];
    prev_active = select(0u, 1u, fid + 1u == cur_frame);
    bits[66u * total_groups + real_group] = cur_frame;
  }
  let was_active = workgroupUniformLoad(&prev_active) != 0u;
  //#end
  //#end
  //#if TRANSPARENCY
  bits[words + word] = now;
  //#else
  //#if BLOCKS
  //#if LISTED
  bits[words + word] = now & ~select(0u, bits[word], was_active);
  //#else
  bits[words + word] = now & ~bits[word];
  //#end
  //#else
  bits[words + word] = now & ~bits[word];
  //#end
  //#end
  bits[word] = now;
  //#end
}
//#end
//#end
