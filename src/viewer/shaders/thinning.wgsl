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
//
// When the points are new, each part also saves the box around them (`SAVES`). In the next frames, a part whose box is out of view or smaller than half a pixel
// needs only its first and its last point, and reads none of the others.

struct Box { low: vec2f, high: vec2f, has_gap: u32 }

fn points_in_part() -> u32 { return clamp(1u << firstLeadingBit(max(position_count() / 2048, 1)), 64, LONGEST_PART); }
const LONGEST_PART = 512u;
const HALF_PIXEL = 0.5;

// Where a point is in pixels, counted from the middle of the axis. `large.jl` draws all points if the camera turns the line.
var<private> scale: vec2f;
var<private> origin: vec2f;
fn pixel_of(p: vec2f) -> vec2f { return origin + scale * p; }
// The sides of the axis that the point is beyond, a bit for each, with room for the width of the line. A missing point is beyond none.
fn sides_of(p: vec2f) -> u32 {
  let edge = 0.5 * scene.size + 2 + scene.px * plot.width;
  let low = p < -edge;
  let high = p > edge;
  return dot(vec4u(vec4<bool>(low, high)), vec4u(1, 2, 4, 8));
}

var<private> chosen: array<u32, LONGEST_PART / 32>;
fn choose(i: u32) { chosen[(i % points_in_part()) / 32] |= 1u << (i % 32); }

@compute @workgroup_size(64) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  let part = points_in_part();
  let start = part * (64 * group.x + local);
  if (start >= position_count()) { return; }
  let end = min(start + part, position_count()) - 1;
  origin = 0.5 * scene.size * to_clip(vec3f(0)).xy;
  scale = 0.5 * scene.size * vec2f((scene.to_clip[u32(plot.space)] * plot.model[0]).x, (scene.to_clip[u32(plot.space)] * plot.model[1]).y);
  //#if SAVES
  var box = Box(vec2f(1e38), vec2f(-1e38), 0);
  for (var i = start; i <= end; i++) {
    let p = position_at(i);
    if (is_point(p)) { box.low = min(box.low, p.xy); box.high = max(box.high, p.xy); } else { box.has_gap = 1; }
  }
  boxes[start / part] = box;
  //#else
  let box = boxes[start / part];
  //#end
  let is_tiny = box.has_gap == 0 && all(abs(scale) * (box.high - box.low) < vec2f(HALF_PIXEL));
  let is_needed = !is_tiny && (sides_of(pixel_of(box.low)) & sides_of(pixel_of(box.high))) == 0;
  var first = select(end, start, is_needed);
  choose(start);
  while (first < end) {
    let from_place = pixel_of(position_at(first).xy);
    var sides = sides_of(from_place);
    // The direction of the straight line, which has the length 1, once a point is far enough from the first one to give it.
    var direction = vec2f(0);
    var is_straight = is_point(position_at(first));
    var last = first;
    var ahead = first;
    var behind = first;
    var most = 0f;
    var least = 0f;
    for (var i = first + 1; i <= end; i++) {
      let place = pixel_of(position_at(i).xy);
      sides &= sides_of(place);
      if (is_straight) {
        let step = place - from_place;
        if (all(direction == vec2f(0)) && dot(step, step) > HALF_PIXEL * HALF_PIXEL) { direction = normalize(step); }
        is_straight = is_point(position_at(i)) && abs(direction.x * step.y - direction.y * step.x) <= HALF_PIXEL;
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
  for (var k = 0u; k < part / 32; k++) { bits[start / 32 + k] = chosen[k]; }
}
