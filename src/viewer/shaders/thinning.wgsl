// Choose the points to draw of a large line. This is the way of Matplotlib's `path.simplify`: follow the line for as long as it stays within half a pixel of a
// straight one. Such a *run* of points is drawn with at most four of them: the first, the last, and the two that are the farthest ahead and behind along the
// straight line. The line through these four covers all between them, so it looks the same.
//
//       behind   first                        last     ahead
//         ●───────●──────·────·──────·──────────●────────●          the points · are left out
//
// A run also goes on for as long as all its points are beyond the same side of the axis, where nothing shows. Then the first and the last point are enough.
//
// The graphics card follows many parts of the line at once. A run ends where its part does, so each part adds a few points. But a part takes time for each of its
// points in turn, and the next line waits for it. So a line has about 4000 parts, and each has 64 to 512 points: see `points_in_part` in `large.jl`.

// When the points are new, a computation of its own (`BLOCKS`) saves the box around each *block* of 1024 points. In each frame, the parts of a block that lies
// out of view then read none of its points.

const BLOCK = 1024u;

//#if BLOCKS
// `blocks` has the lowest x and y of each block, then the highest. Each of 32 invocations finds them for 32 points, and the first one joins the results.
var<workgroup> found: array<vec4f, 32>;
@compute @workgroup_size(32) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  let start = BLOCK * group.x + 32 * local;
  var box = vec4f(vec2f(1e38), vec2f(-1e38));
  for (var i = start; i < min(start + 32, position_count()); i++) {
    let p = position_at(i);
    // The line has a gap here. A box without limits is never out of view.
    if (!is_point(p)) { box = vec4f(vec2f(-1e38), vec2f(1e38)); break; }
    box = vec4f(min(box.xy, p.xy), max(box.zw, p.xy));
  }
  found[local] = box;
  workgroupBarrier();
  if (local == 0) {
    for (var i = 1; i < 32; i++) { box = vec4f(min(box.xy, found[i].xy), max(box.zw, found[i].zw)); }
    blocks[group.x] = box;
  }
}
//#else
fn points_in_part() -> u32 { return clamp(1u << firstLeadingBit(max(position_count() / 2048, 1)), 64, LONGEST_PART); }
const LONGEST_PART = 512u;
const HALF_PIXEL = 0.5;
// The points are chosen for a view that is larger on each side by this many pixels, so that the axis can move a little without a new choice: see `is_near_choice!`.
const MARGIN = 64.0;

// Where a point is in pixels, counted from the middle of the axis. `large.jl` draws all points if the camera turns the line.
var<private> scale: vec2f;
var<private> origin: vec2f;
fn pixel_of(i: u32) -> vec2f { return origin + scale * position_at(i).xy; }
// The sides of the axis that the point is beyond, a bit for each, with room for the width of the line. A missing point is beyond none.
fn sides_of(p: vec2f) -> u32 {
  let edge = 0.5 * scene.size + 2 + scene.px * plot.width + MARGIN;
  let low = p < -edge;
  let high = p > edge;
  return dot(vec4u(vec4<bool>(low, high)), vec4u(1, 2, 4, 8));
}

var<private> chosen: array<u32, LONGEST_PART / 32>;
fn choose(i: u32) { chosen[(i % points_in_part()) / 32] |= 1u << (i % 32); }

// The sides of the axis that the whole block is beyond.
fn sides_of_block(block: u32) -> u32 {
  let box = blocks[block];
  return select(sides_of(origin + scale * box.xy) & sides_of(origin + scale * box.zw), 0, box.x == -1e38);
}

// Whether a block beyond `sides` needs no point at all. The line then goes straight from the block before to the block after. That stays out of view if all
// three are beyond the same side. Near a corner of the axis, a block is beyond two sides, and each two blocks in a row agree on the first one they share.
//
//     beyond the left side     ●  before           ● before
//                              ·  needs no point    ╲
//                              ●  after              ●────●  after, above the axis: the block keeps its first and last point
//
fn needs_no_point(block: u32, sides: u32) -> bool {
  let last = (position_count() - 1) / BLOCK;
  let before = select(sides, sides & sides_of_block(max(block, 1) - 1), block > 0);
  let after = select(sides, sides & sides_of_block(min(block + 1, last)), block < last);
  return before != 0 && after != 0 && (block == 0 || block == last || firstTrailingBit(before) == firstTrailingBit(after));
}

@compute @workgroup_size(64) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  let part = points_in_part();
  let start = part * (64 * group.x + local);
  if (start >= position_count()) { return; }
  let end = min(start + part, position_count()) - 1;
  origin = 0.5 * scene.size * to_clip(vec3f(0)).xy;
  scale = 0.5 * scene.size * vec2f((scene.to_clip[u32(plot.space)] * plot.model[0]).x, (scene.to_clip[u32(plot.space)] * plot.model[1]).y);
  let block = start / BLOCK;
  let sides = sides_of_block(block);
  if (sides == 0) {
    follow(start, end);
  } else if (!needs_no_point(block, sides)) {
    if (start % BLOCK == 0) { choose(start); }
    if ((end + 1) % BLOCK == 0 || end + 1 == position_count()) { choose(end); }
  }
  for (var k = 0u; k < part / 32; k++) { bits[start / 32 + k] = chosen[k]; }
}

fn follow(start: u32, end: u32) {
  var first = start;
  while (first < end) {
    let from_place = pixel_of(first);
    // The direction of the straight line, which has the length 1, once a point is far enough from the first one to give it.
    var direction = vec2f(0);
    var is_straight = is_point(position_at(first));
    var sides = select(0u, sides_of(from_place), is_straight);
    var last = first;
    var ahead = first;
    var behind = first;
    var most = 0f;
    var least = 0f;
    for (var i = first + 1; i <= end; i++) {
      let place = pixel_of(i);
      if (!is_point(position_at(i))) { is_straight = false; sides = 0u; break; }
      sides &= sides_of(place);
      if (is_straight) {
        let step = place - from_place;
        if (all(direction == vec2f(0)) && dot(step, step) > HALF_PIXEL * HALF_PIXEL) { direction = normalize(step); }
        is_straight = abs(direction.x * step.y - direction.y * step.x) <= HALF_PIXEL;
        let along = dot(direction, step);
        if (is_straight && along > most) { most = along; ahead = i; }
        if (is_straight && along < least) { least = along; behind = i; }
      }
      if (!is_straight && sides == 0) { break; }
      last = i;
    }
    choose(first);
    if (is_straight || sides == 0) { choose(ahead); choose(behind); }
    // A run of one point ends here, and the next one begins with the next point.
    first = max(last, first + 1);
  }
  choose(end);
}
//#end
