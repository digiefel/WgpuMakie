// A line is drawn as plain triangles, one strip for each segment. The graphics card finds which of the four places in a pixel they cover:
//
//          3────────────────────────────5
//        ╱ │                            │ ╲       a segment with round ends, and its corners in their order. A wider line has
//      1   │                            │   7     more corners, so that its ends look round. An end that `cap` cuts straight
//      0   │                            │   6     has only the corners 2 and 3, or 4 and 5.
//        ╲ │                            │ ╱
//          2────────────────────────────4
//
// Two segments overlap where they join. This doesn't show in a line without transparency (`SOLID`), so its shader for the pixels only gives the
// color. For any other line, that shader leaves each place to the nearer of the two segments. It also leaves out what lies between two dashes.

struct Corner {
  // Two shaders may draw the same piece, and both have to give a point the same depth.
  @builtin(position) @invariant at: vec4f,
  // The color, or the value that the colormap turns into the color.
  @location(0) color: vec4f,
  //#if HARD
  @location(1) @interpolate(flat) width: f32,
  //#end
  //#if DASHES
  // How far the first point is along the line, and how far the corner is from there, in pixels.
  @location(2) @interpolate(flat) start: f32,
  @location(3) along: f32,
  //#end
  //#if SOLID
  //#else
  @location(4) @interpolate(flat) point: u32,
  // On the screen: the two points of the segment, and the segments before and after it.
  @location(5) @interpolate(flat) ends: vec4f,
  @location(6) @interpolate(flat) before: vec4f,
  @location(7) @interpolate(flat) after: vec4f,
  // From -1 to 1 along and across the segment.
  @location(8) within: vec2f,
  //#end
}

// The points to draw. If a large line needs only some of its points, `list` has them: their count, and then their numbers.
//#if THINNED
fn point_count() -> u32 { return list[0]; }
fn point_number(i: u32) -> u32 { return list[1 + i]; }
//#else
fn point_count() -> u32 { return position_count(); }
fn point_number(i: u32) -> u32 { return i; }
//#end
fn point_at(i: u32) -> vec3f { return position_at(point_number(i)); }
fn has_point(i: i32) -> bool {
  return i >= 0 && i < i32(point_count()) && is_point(point_at(u32(i)));
}

fn piece_count() -> u32 { return select(point_count() - 1, point_count() / 2, plot.segments > 0); }

//#if TESTS
// Where the pieces are, for `hidden.wgsl`: around the two points of a segment. This reads each point once, which the corners of the
// rectangle would do four times.
const PIECE_CORNERS = 2u;
fn piece_corner(piece: u32, corner: u32) -> vec4f {
  let point = point_at(select(piece, 2 * piece, plot.segments > 0) + corner);
  // Far outside of the picture, so that `piece_reach` doesn't bring it back.
  if (!is_point(point)) { return vec4f(1e9, 1e9, 2, 1); }
  let at = to_clip(point);
  if (!(at.w > 1e-5)) { return at; }
  let depth = piece_depth(piece, at.z / at.w, 1, 0.5 * plot.depth_shift);
  return vec4f(at.xy / at.w, depth, 1);
}
// A corner of the rectangle lies as far from its point along the segment as to its side.
fn piece_reach(piece: u32) -> f32 {
  let i = select(piece, 2 * piece, plot.segments > 0);
  let width = scene.px * plot.share_of_width * max(width_at(i), width_at(i + 1));
  return 1.4143 * (0.5 * max(width, 0.8) + 1);
}
//#else
@vertex fn vs(@builtin(vertex_index) corner: u32, @builtin(instance_index) piece: u32) -> Corner {
  return corner_of(drawn(piece, piece_count()), corner);
}

// The corner `i` of a polygon with `count` corners, an even number, around a circle with the radius 1. They come in pairs from left to right, one
// below and one above, so that they make a strip of triangles.
fn around_circle(i: u32, count: u32) -> vec2f {
  let angle = 6.2831853 * (f32(i >> 1) + 0.5) / f32(count);
  return vec2f(-cos(angle), (2 * f32(i & 1) - 1) * sin(angle));
}

fn corner_of(piece: u32, corner: u32) -> Corner {
  var out: Corner;
  out.at = NOWHERE;
  let segments = plot.segments > 0;
  let i = select(piece, 2 * piece, segments);
  if (!has_point(i32(i)) || !has_point(i32(i) + 1)) { return out; }
  let has_before = !segments && has_point(i32(i) - 1);
  let has_after = !segments && has_point(i32(i) + 2);

  let first = point_at(i);
  let second = point_at(i + 1);
  // First come the corners at the first point and then those at the second one, each pair on both sides.
  let at_second = 2 * corner >= u32(plot.corners);
  let side = f32(corner & 1) * 2 - 1;
  var share = f32(at_second);
  //#if CUT
  // Where clip planes cut the segment, the rectangle ends there.
  var shown = vec2f(0, 1);
  for (var k = 0u; k < clip_planes_count(); k++) {
    let a = inside_plane(first, k);
    let b = inside_plane(second, k);
    if (a < 0 && b < 0) { return out; }
    if (a < 0) { shown.x = max(shown.x, a / (a - b)); }
    if (b < 0) { shown.y = min(shown.y, a / (a - b)); }
  }
  if (shown.x >= shown.y) { return out; }
  share = select(shown.x, shown.y, at_second);
  //#end

  if (shows_nothing(color_at(i)) && shows_nothing(color_at(i + 1))) { return out; }

  var a = to_clip(first);
  var b = to_clip(second);
  //#if SOLID
  //#else
  out.point = i;
  let before = to_clip(point_at(select(i, i - 1, has_before)));
  let after = to_clip(point_at(select(i + 1, i + 2, has_after)));
  out.ends = vec4f(to_pixels(a), to_pixels(b));
  // Compare with the neighbors, unless a point is behind the camera or each point has its own width.
  let comparable = !EACH_WIDTH && min(a.w, b.w) > 1e-5;
  if (comparable && has_before && before.w > 1e-5) { out.before = neighbor(out.ends.xy, to_pixels(before), plot.cap == 2 || has_point(i32(i) - 2)); }
  if (comparable && has_after && after.w > 1e-5) { out.after = neighbor(out.ends.zw, to_pixels(after), plot.cap == 2 || has_point(i32(i) + 3)); }
  //#end

  // A point behind the camera moves along the segment to just before it.
  if (a.w <= 1e-5 && b.w <= 1e-5) { return out; }
  if (a.w <= 1e-5) { a = mix(a, b, clamp((1e-4 - a.w) / max(b.w - a.w, 1e-6), 0, 1)); }
  else if (b.w <= 1e-5) { b = mix(b, a, clamp((1e-4 - b.w) / max(a.w - b.w, 1e-6), 0, 1)); }

  let from_px = to_pixels(a);
  let to_px = to_pixels(b);
  let length = distance(from_px, to_px);
  let along = select(vec2f(1, 0), (to_px - from_px) / length, length > 1e-4);
  let across = vec2f(-along.y, along.x);
  var width = scene.px * plot.share_of_width * width_at(select(i, i + 1, at_second));
  //#if NUMBERS
  // The user can point at a thin line too.
  width = max(width, 1.5);
  //#end
  //#if HARD
  out.width = width;
  //#end
  //#if DASHES
  out.start = select(lengths[i], 0, segments);
  //#end
  // How far the corner is from its point: away from the segment, and to its side.
  // The corners go around a circle with a corner at each side of the segment. Its halves are the two ends.
  let around = around_circle(select(corner, corner - 2, at_second), u32(plot.corners) - 2);
  let is_round = select(has_before, has_after, at_second) || plot.cap == 2;
  let reach = 0.5 * width * select(vec2f(f32(plot.cap == 1), 1), abs(around), is_round);
  // Two shaders may round `mix` differently, but both have to give the end of a segment the same color.
  out.color = select(mix(color_at(i), color_at(i + 1), share), color_at(i + 1), share == 1);
  let place = share * length + select(-reach.x, reach.x, at_second);
  //#if DASHES
  out.along = place;
  //#end
  //#if SOLID
  //#else
  out.within = vec2f(2 * place / max(length, 1e-6) - 1, side * reach.y / (0.5 * width));
  //#end

  var pixel = mix(from_px, to_px, share) + along * select(-reach.x, reach.x, at_second) + across * side * reach.y;
  // A graphics card rounds a corner to a small part of a pixel, such as 1/256. Tiny errors of the numbers must not decide in which direction, or
  // a line would change with its place in the frame. So this rounds first, and it leaves simple fractions, which are common, where they are.
  pixel = (floor(pixel * 256 + 0.37) + 0.25) / 256;
  out.at = vec4f(2 * pixel / scene.size - 1, piece_depth(piece, mix(a.z / a.w, b.z / b.w, share), 1, 0.5 * plot.depth_shift), 1);
  return out;
}

//#if DASHES
// The distance to the nearest dash in pixels, negative inside it, at `along` pixels along the line. `pattern` holds it in line
// widths, at places evenly spread over one period of `pattern_length` line widths.
// TODO: GLMakie also moves the dashes next to a joint so that the joint lies in a dash.
fn distance_to_dash(along: f32, width: f32) -> f32 {
  let count = i32(pattern_count());
  let at = fract(along / (width * plot.pattern_length)) * f32(count) - 0.5;
  let i = i32(floor(at));
  return width * mix(pattern_at(u32((i + count) % count)), pattern_at(u32((i + 1) % count)), at - floor(at));
}
//#end

//#if SOLID
//#else
// A segment that joins another one at `joint`: its direction from there, its length, and 1 if its `other` end is round or 2 if it is cut.
// All of it is 0 if there is none.
fn neighbor(joint: vec2f, other: vec2f, is_round: bool) -> vec4f {
  return vec4f(direction(joint, other), distance(joint, other), select(2.0, 1.0, is_round));
}
fn direction(a: vec2f, b: vec2f) -> vec2f { return (b - a) / max(distance(a, b), 1e-4); }

//#if HARD
// Which of the four places in the pixel at `p` the `other` segment draws, and not the one that goes from `joint` in the direction `own`: both
// cover them, but they lie on the side of `other` of the line that halves the angle between the two.
fn is_nearer(p: vec2f, joint: vec2f, own: vec2f, other: vec4f, half_width: f32, or_equal: bool) -> vec4<bool> {
  let x = p.x - joint.x + SAMPLES_X;
  let y = p.y - joint.y - SAMPLES_Y;
  let along = x * other.x + y * other.y;
  let across = y * other.x - x * other.y;
  let beyond = max(max(-along, (along - other.z) * select(1.0, 1e6, other.w > 1)), vec4f(0));
  // The two segments compute the same number with another sign, so exactly one of them draws.
  let side = x * (own.x - other.x) + y * (own.y - other.y);
  let covers = beyond * beyond + across * across <= vec4f(half_width * half_width);
  return select(vec4<bool>(false), covers & ((side < vec4f(0)) | (vec4<bool>(or_equal) & (side == vec4f(0)))), other.w > 0);
}
fn neighbor_draws(in: Corner) -> vec4<bool> {
  let p = vec2f(in.at.x - scene.corner.x, scene.size.y - in.at.y + scene.corner.y);
  let own = direction(in.ends.xy, in.ends.zw);
  return is_nearer(p, in.ends.xy, own, in.before, 0.5 * in.width, false) | is_nearer(p, in.ends.zw, -own, in.after, 0.5 * in.width, true);
}
//#end
//#end

@fragment fn fs(in: Corner) -> Painted {
  var out: Painted;
  var color = final_color(in.color);
  //#if PAINTED
  color = repaint(color, 1, in.at, clamp(in.within, vec2f(-1), vec2f(1)), in.point);
  //#end
  //#if SOLID
  //#else
  color.a *= presence_at(in.point);
  //#end
  //#if VALUES
  if (color.a <= 0) { discard; }
  //#end
  //#if NUMBERS
  out.part = numbered(in.point);
  //#end
  paint(&out, color, in.at.z);
  //#if HARD
  var covers = vec4<bool>(true);
  //#if DASHES
  let along = in.start + in.along + dpdx(in.along) * SAMPLES_X + dpdy(in.along) * SAMPLES_Y;
  covers = vec4f(distance_to_dash(along.x, in.width), distance_to_dash(along.y, in.width), distance_to_dash(along.z, in.width), distance_to_dash(along.w, in.width)) < vec4f(0);
  //#end
  //#if SOLID
  //#else
  covers = covers & !neighbor_draws(in);
  //#end
  out.samples = mask(covers);
  //#end
  return out;
}
//#end
