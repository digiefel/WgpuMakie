// Choose the points to draw of a large opaque line (2D or 3D, single-color or multi-color).
// This is the way of Matplotlib's `path.simplify`: follow the line for as long as it stays within half a pixel of a
// straight one (and within depth and color tolerances in 3D / multi-color). Such a *run* of points is drawn with at most four of them:
// the first, the last, and the two that are the farthest ahead and behind along the straight line.
//
//       behind   first                        last     ahead
//         ●───────●──────·────·──────·──────────●────────●          the points · are left out
//
// A run also goes on for as long as all its points are beyond the same side of the axis, where nothing shows. Then the first and the last point are enough.
//
// The graphics card follows many parts of the line at once. A line has about 4000 parts, and each has 64 to 512 points: see `points_in_part` in `large.jl`.

// Every part fits inside one group of 1024. Its unified 32-byte box survives pans and zooms.
struct Block { low: vec3f, flags: u32, high: vec3f, extra: u32 }
const GROUP = 1024u;
const BLOCK_READY = 1u;
const BLOCK_GAP = 2u;
const BLOCK_UNIFORM_COLOR = 4u;
const BLOCK_COLOR_GAP = 8u;
const HALF_PIXEL = 0.5;
const DEPTH_TOL = 1e-4;
const COLOR_TOL = 0.015;
const VALUE_TOL_SHARE = 0.006;

fn value_region(v: f32) -> u32 {
  if (v < plot.colorrange.x) { return 0u; }
  if (v > plot.colorrange.y) { return 2u; }
  if (!(v >= plot.colorrange.x && v <= plot.colorrange.y)) { return 3u; }
  return 1u;
}
fn color_tol() -> f32 {
  //#if VALUES
  return VALUE_TOL_SHARE * max(plot.colorrange.y - plot.colorrange.x, 1e-20);
  //#else
  return COLOR_TOL;
  //#end
}
fn colors_near(a: vec4f, b: vec4f, ra: u32, rb: u32, tol: f32) -> bool {
  //#if VALUES
  return ra == rb && (ra != 1u || abs(a.x - b.x) <= tol);
  //#else
  return all(abs(a - b) <= vec4f(tol));
  //#end
}

//#if BLOCKS
var<workgroup> bounds: array<Block, 32>;
var<workgroup> ref_colors: array<vec4f, 32>;
var<workgroup> ref_meta: array<u32, 32>;
@compute @workgroup_size(32) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  let start = GROUP * group.x;
  let end = min(start + GROUP, position_count());
  let tol = color_tol();
  var box = Block(vec3f(1e38), 0u, vec3f(-1e38), 0u);
  var has_ref = false;
  var ref_c = vec4f(0);
  var ref_r = 0u;
  var is_uniform = true;
  for (var i = start + local; i < end; i += 32u) {
    let p = position_at(i);
    if (!is_point(p)) {
      box.flags |= BLOCK_GAP;
    } else {
      box.low = min(box.low, p);
      box.high = max(box.high, p);
    }
    if (EACH_COLOR) {
      let c = color_at(i);
      if (shows_nothing(c)) {
        box.flags |= BLOCK_COLOR_GAP;
        is_uniform = false;
      } else {
        let r = value_region(c.x);
        if (!has_ref) {
          has_ref = true;
          ref_c = c;
          ref_r = r;
        } else if (is_uniform && !colors_near(c, ref_c, r, ref_r, tol)) {
          is_uniform = false;
        }
      }
    }
  }
  bounds[local] = box;
  if (EACH_COLOR) {
    ref_colors[local] = ref_c;
    ref_meta[local] = ref_r | select(0u, 4u, has_ref) | select(0u, 8u, is_uniform);
  }
  workgroupBarrier();
  if (local == 0u) {
    var has_base = false;
    var base_c = vec4f(0);
    var base_r = 0u;
    var all_uniform = true;
    for (var i = 0u; i < 32u; i++) {
      let b = bounds[i];
      box.low = min(box.low, b.low);
      box.high = max(box.high, b.high);
      box.flags |= b.flags;
      if (EACH_COLOR) {
        let m = ref_meta[i];
        if ((m & 8u) == 0u) { all_uniform = false; }
        if ((m & 4u) != 0u) {
          let r = m & 3u;
          let c = ref_colors[i];
          if (!has_base) {
            has_base = true;
            base_c = c;
            base_r = r;
          } else if (all_uniform && !colors_near(c, base_c, r, base_r, tol)) {
            all_uniform = false;
          }
        }
      }
    }
    var flags = BLOCK_READY | box.flags;
    if (EACH_COLOR && all_uniform && (flags & (BLOCK_GAP | BLOCK_COLOR_GAP)) == 0u) {
      flags |= BLOCK_UNIFORM_COLOR;
    }
    box.flags = flags;
    blocks[group.x] = box;
  }
}
//#else
fn points_in_part() -> u32 { return clamp(1u << firstLeadingBit(max(position_count() / 2048, 1)), 64, LONGEST_PART); }
const LONGEST_PART = 512u;

var<private> chosen: array<u32, LONGEST_PART / 32>;
fn choose(i: u32) { chosen[(i % points_in_part()) / 32] |= 1u << (i % 32); }

//#if WORLD
fn sides_of_3d(p: vec2f, z: f32) -> u32 {
  let edge = 0.5 * scene.size + 2 + scene.px * plot.width;
  let low = p < -edge;
  let high = p > edge;
  var out = dot(vec4u(vec4<bool>(low, high)), vec4u(1u, 2u, 4u, 8u));
  if (z < 0.0) { out |= 16u; }
  if (z > 1.0) { out |= 32u; }
  return out;
}
struct BoxTest { sides: u32, is_tiny: bool }
fn test_block_3d(group: u32) -> BoxTest {
  let box = blocks[group];
  if ((box.flags & BLOCK_GAP) != 0u || box.low.x > box.high.x) { return BoxTest(0u, false); }
  var behind = 0u;
  var sides = 63u;
  var px_low = vec2f(1e30);
  var px_high = vec2f(-1e30);
  var z_low = 1e30;
  var z_high = -1e30;
  for (var i = 0u; i < 8u; i++) {
    let at = to_clip(select(box.low, box.high, vec3<bool>((i & 1u) != 0u, (i & 2u) != 0u, (i & 4u) != 0u)));
    if (!(at.w > 1e-5)) {
      behind++;
      sides &= 16u;
      continue;
    }
    let px = 0.5 * scene.size * at.xy / at.w;
    let z = picture_depth(at.z, at.w, 0.5 * plot.depth_shift) / at.w;
    sides &= sides_of_3d(px, z);
    px_low = min(px_low, px);
    px_high = max(px_high, px);
    z_low = min(z_low, z);
    z_high = max(z_high, z);
  }
  if (behind == 8u) { return BoxTest(16u, false); }
  if (behind > 0u) { return BoxTest(0u, false); }
  let color_ok = !EACH_COLOR || (box.flags & BLOCK_UNIFORM_COLOR) != 0u;
  let is_tiny = color_ok && (box.flags & (BLOCK_GAP | BLOCK_COLOR_GAP)) == 0u && all(px_high - px_low < vec2f(HALF_PIXEL)) && (z_high - z_low < DEPTH_TOL);
  return BoxTest(sides, is_tiny);
}
fn outside(group: u32) -> u32 { return test_block_3d(group).sides; }
//#else
// Where a point is in pixels, counted from the middle of the axis.
var<private> scale: vec2f;
var<private> origin: vec2f;
fn pixel_of(i: u32) -> vec2f { return origin + scale * position_at(i).xy; }
// The sides of the axis that the point is beyond, a bit for each, with room for the width of the line. A missing point is beyond none.
fn sides_of(p: vec2f) -> u32 {
  // Include one extra tile on each side for panning (TILE and reuse_points! in large.jl).
  let edge = 0.5 * scene.size + 2 + scene.px * plot.width + 64;
  let low = p < -edge;
  let high = p > edge;
  return dot(vec4u(vec4<bool>(low, high)), vec4u(1, 2, 4, 8));
}
// Both opposite corners suffice because the axes can flip but cannot turn.
fn outside(group: u32) -> u32 {
  let box = blocks[group];
  if ((box.flags & BLOCK_GAP) != 0u || box.low.x > box.high.x) { return 0u; }
  return sides_of(origin + scale * box.low.xy) & sides_of(origin + scale * box.high.xy);
}
//#end

// Each boundary has one agreed side, even near a corner. A chain may disappear
// only if both ends stay beyond that same side. Otherwise keep its two anchors.
fn skip_group(group: u32, sides: u32) -> bool {
  let last = arrayLength(&blocks) - 1;
  if (last == 0) { return true; }
  if (group == 0) { return (sides & outside(1)) != 0; }
  if (group == last) { return (sides & outside(group - 1)) != 0; }
  let before = sides & outside(group - 1);
  let after = sides & outside(group + 1);
  return before != 0 && firstTrailingBit(before) == firstTrailingBit(after);
}

@compute @workgroup_size(64) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  let part = points_in_part();
  let start = part * (64 * group.x + local);
  if (start >= position_count()) { return; }
  let end = min(start + part, position_count()) - 1;
  let block = start / GROUP;
  let box = blocks[block];
  let uniform_color = !EACH_COLOR || (box.flags & BLOCK_UNIFORM_COLOR) != 0u;
  //#if WORLD
  let info = test_block_3d(block);
  let sides = info.sides;
  let is_tiny = info.is_tiny;
  //#else
  origin = 0.5 * scene.size * to_clip(vec3f(0)).xy;
  scale = 0.5 * scene.size * vec2f((scene.to_clip[u32(plot.space)] * plot.model[0]).x, (scene.to_clip[u32(plot.space)] * plot.model[1]).y);
  let sides = outside(block);
  let is_tiny = (box.flags & (BLOCK_GAP | BLOCK_COLOR_GAP)) == 0u && all(abs(scale) * (box.high.xy - box.low.xy) < vec2f(HALF_PIXEL));
  //#end
  if (sides == 0u) {
    if (is_tiny) {
      if (start % GROUP == 0u) { choose(start); }
      if ((end + 1u) % GROUP == 0u || end + 1u == position_count()) {
        //#if WORLD
        //#else
        if (EACH_COLOR && !uniform_color && end > start) { choose(end - 1u); }
        //#end
        choose(end);
      }
    } else {
      follow(start, end, uniform_color);
    }
  } else if (!skip_group(block, sides)) {
    if (start % GROUP == 0u) { choose(start); }
    if ((end + 1u) % GROUP == 0u || end + 1u == position_count()) { choose(end); }
  }
  // Overwrite the last view's bits even when nothing survived.
  for (var k = 0u; k < part / 32; k++) { bits[start / 32 + k] = chosen[k]; }
}

fn follow(start: u32, end: u32, uniform_color: bool) {
  let tol = color_tol();
  var first = start;
  while (first < end) {
    let p0 = position_at(first);
    //#if WORLD
    let c0 = to_clip(p0);
    var is_straight = is_point(p0) && c0.w > 1e-5;
    let from_place = select(vec2f(0), 0.5 * scene.size * c0.xy / max(c0.w, 1e-5), is_straight);
    let z_first = select(0.0, picture_depth(c0.z, c0.w, 0.5 * plot.depth_shift) / max(c0.w, 1e-5), is_straight);
    var sides = select(0u, sides_of_3d(from_place, z_first), is_straight);
    var z_slope = 0f;
    var z_locked = false;
    var nearest = first;
    var min_z = z_first;
    //#else
    let from_place = pixel_of(first);
    var is_straight = is_point(p0);
    var sides = select(0u, sides_of(from_place), is_straight);
    var clump_last = first;
    //#end
    var direction = vec2f(0);
    var last = first;
    var ahead = first;
    var behind = first;
    var most = 0f;
    var least = 0f;
    var col_first = vec4f(0);
    var col_region = 0u;
    var col_slope = vec4f(0);
    var col_locked = false;
    if (EACH_COLOR && !uniform_color) {
      col_first = color_at(first);
      if (shows_nothing(col_first)) { is_straight = false; sides = 0u; }
      col_region = value_region(col_first.x);
    }
    for (var i = first + 1u; i <= end; i++) {
      let pi = position_at(i);
      if (!is_point(pi)) { is_straight = false; sides = 0u; break; }
      //#if WORLD
      let ci = to_clip(pi);
      if (!(ci.w > 1e-5)) { is_straight = false; sides = 0u; break; }
      let place = 0.5 * scene.size * ci.xy / ci.w;
      let zi = picture_depth(ci.z, ci.w, 0.5 * plot.depth_shift) / ci.w;
      sides &= sides_of_3d(place, zi);
      //#else
      let place = pixel_of(i);
      sides &= sides_of(place);
      //#end
      if (is_straight) {
        let step = place - from_place;
        let in_clump = dot(step, step) <= 0.25 * 0.25;
        if (all(direction == vec2f(0)) && dot(step, step) > HALF_PIXEL * HALF_PIXEL) { direction = normalize(step); }
        let no_dir = all(direction == vec2f(0));
        //#if WORLD
        if (no_dir) {
          if (zi < min_z) { min_z = zi; nearest = i; }
          if (EACH_COLOR && !uniform_color && shows_nothing(color_at(i))) { is_straight = false; }
        } else {
          is_straight = abs(direction.x * step.y - direction.y * step.x) <= HALF_PIXEL;
        }
        //#else
        is_straight = abs(direction.x * step.y - direction.y * step.x) <= HALF_PIXEL;
        //#end
        let along = dot(direction, step);
        //#if WORLD
        if (is_straight && !no_dir) {
          let dz = zi - (z_first + z_slope * along);
          if (abs(dz) > DEPTH_TOL) {
            if (!z_locked && abs(along) > HALF_PIXEL) {
              let s = (zi - z_first) / along;
              if (abs(s * least) <= DEPTH_TOL && abs(s * most) <= DEPTH_TOL) {
                z_slope = s;
                z_locked = true;
              } else {
                is_straight = false;
              }
            } else {
              is_straight = false;
            }
          }
        }
        //#end
        if (is_straight && EACH_COLOR && !uniform_color) {
          //#if WORLD
          if (!no_dir) {
          //#else
          if (true) {
          //#end
            let coli = color_at(i);
            if (shows_nothing(coli)) {
              is_straight = false;
            }
            //#if WORLD
            else {
            //#else
            else if (in_clump && no_dir) {
              clump_last = i;
            } else {
            //#end
              let ri = value_region(coli.x);
              //#if VALUES
              if (ri != col_region) {
                is_straight = false;
              } else if (ri == 1u) {
                let pred = col_first.x + col_slope.x * along;
                if (abs(coli.x - pred) > tol) {
                  if (!col_locked && abs(along) > HALF_PIXEL) {
                    let s = (coli.x - col_first.x) / along;
                    if (abs(s * least) <= tol && abs(s * most) <= tol) {
                      col_slope.x = s;
                      col_locked = true;
                    } else {
                      is_straight = false;
                    }
                  } else {
                    is_straight = false;
                  }
                }
              }
              //#else
              let pred = col_first + col_slope * along;
              if (any(abs(coli - pred) > vec4f(tol))) {
                if (!col_locked && abs(along) > HALF_PIXEL) {
                  let s = (coli - col_first) / along;
                  if (all(abs(s * least) <= vec4f(tol)) && all(abs(s * most) <= vec4f(tol))) {
                    col_slope = s;
                    col_locked = true;
                  } else {
                    is_straight = false;
                  }
                } else {
                  is_straight = false;
                }
              }
              //#end
            }
          }
        }
        //#if WORLD
        if (is_straight && !no_dir) {
          if (along > most) { most = along; ahead = i; }
          if (along < least) { least = along; behind = i; }
        }
        //#else
        if (is_straight && along > most) { most = along; ahead = i; }
        if (is_straight && along < least) { least = along; behind = i; }
        //#end
      }
      if (!is_straight && sides == 0u) { break; }
      last = i;
    }
    choose(first);
    if (is_straight || sides == 0u) {
      //#if WORLD
      if (all(direction == vec2f(0))) { choose(nearest); }
      else { choose(ahead); choose(behind); }
      //#else
      choose(ahead);
      choose(behind);
      if (EACH_COLOR && !uniform_color && clump_last > first) { choose(clump_last); }
      //#end
    }
    // A run of one point ends here, and the next one begins with the next point.
    first = max(last, first + 1u);
  }
  choose(end);
}
//#end
