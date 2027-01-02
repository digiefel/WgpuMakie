// Simplify opaque 2D/3D lines (single- or multi-color): merge consecutive points within 0.5 px (plus depth & color tolerances) of a straight run.
// Each run keeps at most 4 points: first, last, farthest ahead, and farthest behind. In a dense line that goes back and forth, such as noise, the
// strokes of a run lie side by side and cover a band, but the kept points draw it only as wide as the line. So there the band may be no wider than
// an eighth of the line's width. A wider one would leave light stripes between the runs. Offscreen chains stay merged until a side changes.
const GROUP = 1024u;
const HALF_PIXEL = 0.5;
const DEPTH_TOL = 1e-4;
const COLOR_TOL = 0.015;
const VALUE_TOL_SHARE = 0.006;

//#if BLOCKS
var<workgroup> bounds: array<Block, 32>;
@compute @workgroup_size(32) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  let start = GROUP * group.x;
  let end = min(start + GROUP, position_count());
  var box = Block(vec3f(1e38), 0, vec3f(-1e38), 0);
  for (var i = start + local; i < end; i += 32) {
    let p = position_at(i);
    if (!is_point(p)) { box.flags |= BLOCK_GAP; }
    else { box.low = min(box.low, p); box.high = max(box.high, p); }
  }
  bounds[local] = box;
  workgroupBarrier();
  if (local == 0) {
    for (var i = 1u; i < 32; i++) {
      box.low = min(box.low, bounds[i].low);
      box.high = max(box.high, bounds[i].high);
      box.flags |= bounds[i].flags;
    }
    box.flags |= BLOCK_READY;
    blocks[group.x] = box;
  }
}
//#else
const LONGEST_PART = 512u;
//#if VALUES
fn value_region(v: f32) -> u32 {
  if (v < plot.colorrange.x) { return 0; }
  if (v > plot.colorrange.y) { return 2; }
  if (!(v >= plot.colorrange.x && v <= plot.colorrange.y)) { return 3; }
  return 1;
}
//#end
fn color_tol() -> f32 {
  //#if VALUES
  return VALUE_TOL_SHARE * max(plot.colorrange.y - plot.colorrange.x, 1e-20);
  //#else
  return COLOR_TOL;
  //#end
}
fn points_in_part() -> u32 { return clamp(1u << firstLeadingBit(max(position_count() / 2048, 1)), 64, LONGEST_PART); }
var<private> chosen: array<u32, LONGEST_PART / 32>;
var<private> scale: vec2f;
var<private> origin: vec2f;
fn choose(i: u32) { chosen[(i % points_in_part()) / 32] |= 1u << (i % 32); }

struct Slope { rate: vec4f, locked: bool, ok: bool }
fn check_slope(val: vec4f, base: vec4f, s: vec4f, locked: bool, tol: f32, along: f32, least: f32, most: f32) -> Slope {
  if (all(abs(val - (base + s * along)) <= vec4f(tol))) { return Slope(s, locked, true); }
  if (!locked && abs(along) > HALF_PIXEL) {
    let r = (val - base) / along;
    if (all(abs(r * least) <= vec4f(tol)) && all(abs(r * most) <= vec4f(tol))) { return Slope(r, true, true); }
  }
  return Slope(s, locked, false);
}

fn project(p: vec3f) -> vec4f {
  //#if WORLD
  let c = to_clip(p);
  return vec4f(0.5 * scene.size * c.xy / max(c.w, 1e-5), picture_depth(c.z, c.w, 0.5 * plot.depth_shift) / max(c.w, 1e-5), c.w);
  //#else
  return vec4f(origin + scale * p.xy, 0, 1);
  //#end
}

fn sides_of(p: vec3f) -> u32 {
  //#if WORLD
  let e = 0.5 * scene.size + 2 + scene.px * plot.width;
  //#else
  let e = 0.5 * scene.size + 66 + scene.px * plot.width;
  //#end
  var out = u32(p.x < -e.x) | (u32(p.y < -e.y) << 1) | (u32(p.x > e.x) << 2) | (u32(p.y > e.y) << 3);
  //#if WORLD
  out |= (u32(p.z < 0) << 4) | (u32(p.z > 1) << 5);
  //#end
  return out;
}

struct BoxTest { sides: u32, is_tiny: bool }
fn test_block(group: u32) -> BoxTest {
  let box = blocks[group];
  if ((box.flags & BLOCK_GAP) != 0 || box.low.x > box.high.x) { return BoxTest(0, false); }
  //#if WORLD
  var behind = 0u; var sides = 63u;
  var pl = vec2f(1e30); var ph = vec2f(-1e30); var zl = 1e30; var zh = -1e30;
  for (var i = 0u; i < 8; i++) {
    let p = project(select(box.low, box.high, vec3<bool>((i & 1) != 0, (i & 2) != 0, (i & 4) != 0)));
    if (!(p.w > 1e-5)) { behind++; sides &= 16; continue; }
    sides &= sides_of(p.xyz);
    pl = min(pl, p.xy); ph = max(ph, p.xy); zl = min(zl, p.z); zh = max(zh, p.z);
  }
  if (behind == 8) { return BoxTest(16, false); }
  if (behind > 0) { return BoxTest(0, false); }
  return BoxTest(sides, !EACH_COLOR && all(ph - pl < vec2f(HALF_PIXEL)) && zh - zl < DEPTH_TOL);
  //#else
  let sides = sides_of(project(box.low).xyz) & sides_of(project(box.high).xyz);
  return BoxTest(sides, !EACH_COLOR && all(abs(scale) * (box.high.xy - box.low.xy) < vec2f(HALF_PIXEL)));
  //#end
}
fn skip_group(group: u32, sides: u32) -> bool {
  let last = (position_count() + 1023) / 1024 - 1;
  if (last == 0) { return true; }
  if (group == 0) { return (sides & test_block(1).sides) != 0; }
  if (group == last) { return (sides & test_block(group - 1).sides) != 0; }
  let before = sides & test_block(group - 1).sides;
  let after = sides & test_block(group + 1).sides;
  return before != 0 && firstTrailingBit(before) == firstTrailingBit(after);
}

@compute @workgroup_size(64) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  let part = points_in_part();
  let start = part * (64 * group.x + local);
  let limit = ((position_count() + 1023) / 1024) * 1024;
  if (start >= limit) { return; }
  if (start < position_count()) {
    let end = min(start + part, position_count()) - 1;
    let block = start / GROUP;
    //#if WORLD
    //#else
    origin = 0.5 * scene.size * to_clip(vec3f(0)).xy;
    scale = 0.5 * scene.size * vec2f((scene.to_clip[u32(plot.space)] * plot.model[0]).x, (scene.to_clip[u32(plot.space)] * plot.model[1]).y);
    //#end
    let info = test_block(block);
    if (info.sides == 0 && !info.is_tiny) {
      follow(start, end);
    } else if (info.sides == 0 || !skip_group(block, info.sides)) {
      if (start % GROUP == 0) { choose(start); }
      if ((end + 1) % GROUP == 0 || end + 1 == position_count()) { choose(end); }
    }
  }
  for (var k = 0u; k < part / 32; k++) { bits[start / 32 + k] = chosen[k]; }
}

fn follow(start: u32, end: u32) {
  let tol = color_tol();
  var first = start;
  while (first < end) {
    let p0 = position_at(first);
    let q0 = project(p0);
    var is_straight = is_point(p0) && q0.w > 1e-5;
    let from_place = select(vec2f(0), q0.xy, is_straight);
    let z_first = select(0.0, q0.z, is_straight);
    var sides = select(0u, sides_of(q0.xyz), is_straight);
    var z_slope = 0.0; var z_locked = false; var nearest = first; var min_z = z_first;
    var clump_last = first;
    var direction = vec2f(0);
    var last = first; var ahead = first; var behind = first;
    var most = 0.0; var least = 0.0;
    var left = 0.0; var right = 0.0; var turns = false;
    var col_first = vec4f(0); var col_region = 0u;
    var col_slope = vec4f(0); var col_locked = false;
    if (EACH_COLOR) {
      col_first = color_at(first);
      if (shows_nothing(col_first)) { is_straight = false; sides = 0; }
      //#if VALUES
      col_region = value_region(col_first.x);
      //#end
    }
    for (var i = first + 1; i <= end; i++) {
      let pi = position_at(i);
      if (!is_point(pi)) { is_straight = false; sides = 0; break; }
      let qi = project(pi);
      if (!(qi.w > 1e-5)) { is_straight = false; sides = 0; break; }
      sides &= sides_of(qi.xyz);
      if (is_straight) {
        let step = qi.xy - from_place;
        let d2 = dot(step, step);
        if (all(direction == vec2f(0)) && d2 > HALF_PIXEL * HALF_PIXEL) { direction = normalize(step); }
        let no_dir = all(direction == vec2f(0));
        //#if WORLD
        if (no_dir) {
          if (qi.z < min_z) { min_z = qi.z; nearest = i; }
          if (EACH_COLOR && shows_nothing(color_at(i))) { is_straight = false; }
        } else { is_straight = abs(direction.x * step.y - direction.y * step.x) <= HALF_PIXEL; }
        //#else
        is_straight = abs(direction.x * step.y - direction.y * step.x) <= HALF_PIXEL;
        //#end
        let along = dot(direction, step);
        let across = direction.x * step.y - direction.y * step.x;
        left = min(left, across); right = max(right, across);
        turns = turns || most - along > HALF_PIXEL;
        is_straight = is_straight && !(turns && right - left > min(HALF_PIXEL, 0.125 * scene.px * plot.width));
        //#if WORLD
        if (is_straight && !no_dir) {
          let zr = check_slope(vec4f(qi.z), vec4f(z_first), vec4f(z_slope), z_locked, DEPTH_TOL, along, least, most);
          z_slope = zr.rate.x; z_locked = zr.locked; is_straight = zr.ok;
        }
        let check_col = !no_dir;
        //#else
        let check_col = true;
        //#end
        if (is_straight && EACH_COLOR && check_col) {
          let coli = color_at(i);
          if (shows_nothing(coli)) { is_straight = false; }
          //#if WORLD
          else {
          //#else
          else if (no_dir && d2 <= 0.25 * 0.25) { clump_last = i; }
          else {
          //#end
            var test_c = true;
            //#if VALUES
            let ri = value_region(coli.x);
            if (ri != col_region) { is_straight = false; }
            test_c = ri == 1;
            //#end
            if (is_straight && test_c) {
              let cr = check_slope(coli, col_first, col_slope, col_locked, tol, along, least, most);
              col_slope = cr.rate; col_locked = cr.locked; is_straight = cr.ok;
            }
          }
        }
        if (is_straight) {
          if (along > most) { most = along; ahead = i; }
          if (along < least) { least = along; behind = i; }
        }
      }
      if (!is_straight && sides == 0) { break; }
      last = i;
    }
    choose(first);
    if (is_straight || sides == 0) {
      //#if WORLD
      if (all(direction == vec2f(0))) { choose(nearest); }
      else { choose(ahead); choose(behind); }
      //#else
      choose(ahead); choose(behind);
      if (EACH_COLOR && clump_last > first) { choose(clump_last); }
      //#end
    }
    first = max(last, first + 1);
  }
  choose(end);
}
//#end
