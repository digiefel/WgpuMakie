// A line without transparency is drawn as plain triangles, one strip for each segment. The graphics card finds which of the four places in a
// pixel they cover, so the shader for the pixels only has to give the color, and to leave out what lies between two dashes:
//
//          3────────────────────────────5
//        ╱ │                            │ ╲       a segment with round ends, and its corners in their order. A wider line has
//      1   │                            │   7     more corners, so that its ends look round. An end that `cap` cuts straight
//      0   │                            │   6     has only the corners 2 and 3, or 4 and 5.
//        ╲ │                            │ ╱
//          2────────────────────────────4
//
// A line that is see-through is a rectangle for each of its segments, which is wide enough for its soft edges. The shader for
// the pixels computes how much of a pixel the segment covers.
//
//        ┌──────────────────────────────────────┐
//        │  ╭────────────────────────────────╮  │   round where the next segment joins,
//        │ (  •────────────────────────────•  ) │   and else as `cap` says
//        │  ╰────────────────────────────────╯  │
//        └──────────────────────────────────────┘
//             first point              second point

//#if SOLID
struct Corner {
  // Two shaders may draw the same piece, and both have to give a point the same depth.
  @builtin(position) @invariant at: vec4f,
  // The color, or the value that the colormap turns into the color.
  @location(0) color: vec4f,
  //#if DASHES
  // How far the first point is along the line, how far the corner is from there, and the width, in pixels.
  @location(1) @interpolate(flat) start: f32,
  @location(2) along: f32,
  @location(3) width: f32,
  //#end
}
//#else
struct Corner {
  // Two shaders may draw the same piece, and both have to give a point the same depth.
  @builtin(position) @invariant at: vec4f,
  // In pixels: along the segment from its first point, and to its side.
  @location(0) place: vec2f,
  //#if VALUES
  // The value that the colormap turns into the color.
  @location(1) value: f32,
  //#else
  // From 0 at the first point to 1 at the second one.
  @location(1) share: f32,
  //#end
  // Half of the width in pixels, and how much of its color a line keeps that is thinner than what is drawn.
  @location(2) half_width: f32,
  @location(3) weight: f32,
  @location(4) @interpolate(flat) length: f32,
  @location(5) @interpolate(flat) point: u32,
  // Whether another segment joins at the first point, and at the second one.
  @location(6) @interpolate(flat) joined: vec2f,
  // On the screen: the point before the segment and its first point, then its second point and the next one.
  @location(7) @interpolate(flat) before_first: vec4f,
  @location(8) @interpolate(flat) second_after: vec4f,
  // Whether to compare with the segment before and with the one after, and whether those two join another one.
  @location(9) @interpolate(flat) neighbors: vec4f,
  @location(10) pixel: vec2f,
  //#if DASHES
  @location(11) @interpolate(flat) start: f32,
  //#end
}
//#end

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

@vertex fn vs(@builtin(vertex_index) corner: u32, @builtin(instance_index) piece: u32) -> Corner {
  return corner_of(drawn(piece, piece_count()), corner);
}

//#if SOLID
// The corner `i` of a polygon with `count` corners, an even number, around a circle with the radius 1. They come in pairs from left to right, one
// below and one above, so that they make a strip of triangles.
fn around_circle(i: u32, count: u32) -> vec2f {
  let angle = 6.2831853 * (f32(i >> 1) + 0.5) / f32(count);
  return vec2f(-cos(angle), (2 * f32(i & 1) - 1) * sin(angle));
}
//#end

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
  //#if SOLID
  let at_second = 2 * corner >= u32(plot.corners);
  //#else
  let at_second = corner >= 2;
  //#end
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

  var a = to_clip(first);
  var b = to_clip(second);
  //#if SOLID
  if (shows_nothing(color_at(i)) && shows_nothing(color_at(i + 1))) { return out; }
  //#else
  out.point = i;
  out.joined = vec2f(f32(has_before), f32(has_after));
  let before = to_clip(point_at(select(i, i - 1, has_before)));
  let after = to_clip(point_at(select(i + 1, i + 2, has_after)));
  // Compare with the neighbors, unless a point is behind the camera or each point has its own width.
  let comparable = !EACH_WIDTH && min(a.w, b.w) > 1e-5;
  out.neighbors = select(vec4f(0), vec4f(1), vec4<bool>(
    comparable && has_before && before.w > 1e-5,
    comparable && has_after && after.w > 1e-5,
    has_before && has_point(i32(i) - 2),
    has_after && has_point(i32(i) + 3),
  ));
  out.before_first = vec4f(to_pixels(before), to_pixels(a));
  out.second_after = vec4f(to_pixels(b), to_pixels(after));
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
  let width = scene.px * plot.share_of_width * width_at(select(i, i + 1, at_second));
  //#if DASHES
  out.start = select(lengths[i], 0, segments);
  //#end
  // How far the corner is from its point: away from the segment, and to its side.
  //#if SOLID
  // The corners go around a circle with a corner at each side of the segment. Its halves are the two ends.
  let around = around_circle(select(corner, corner - 2, at_second), u32(plot.corners) - 2);
  let is_round = select(has_before, has_after, at_second) || plot.cap == 2;
  let reach = 0.5 * width * select(vec2f(f32(plot.cap == 1), 1), abs(around), is_round);
  out.color = mix(color_at(i), color_at(i + 1), share);
  //#if DASHES
  out.along = share * length + select(-reach.x, reach.x, at_second);
  out.width = width;
  //#end
  //#else
  out.weight = clamp(width / 0.8, 0, 1);
  out.half_width = 0.5 * max(width, 0.8);
  let reach = vec2f(out.half_width + 1);
  out.place = vec2f(share * length + select(-reach.x, reach.x, at_second), side * reach.y);
  //#if VALUES
  out.value = mix(color_at(i).x, color_at(i + 1).x, share);
  //#else
  out.share = share;
  //#end
  out.length = length;
  //#end

  var pixel = mix(from_px, to_px, share) + along * select(-reach.x, reach.x, at_second) + across * side * reach.y;
  //#if SOLID
  // A graphics card rounds a corner to a small part of a pixel, such as 1/256. Tiny errors of the numbers must not decide in which direction, or
  // a line would change with its place in the frame. So this rounds first, and it leaves simple fractions, which are common, where they are.
  pixel = (floor(pixel * 256 + 0.37) + 0.25) / 256;
  //#else
  out.pixel = pixel;
  //#end
  out.at = vec4f(2 * pixel / scene.size - 1, piece_depth(piece, picture_depth(mix(a.z / a.w, b.z / b.w, share), 1, 0.5 * plot.depth_shift), 1), 1);
  return out;
}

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
  let depth = piece_depth(piece, picture_depth(at.z / at.w, 1, 0.5 * plot.depth_shift), 1);
  return vec4f(at.xy / at.w, depth, 1);
}
// A corner of the rectangle lies as far from its point along the segment as to its side.
fn piece_reach(piece: u32) -> f32 {
  let i = select(piece, 2 * piece, plot.segments > 0);
  let width = scene.px * plot.share_of_width * max(width_at(i), width_at(i + 1));
  return 1.4143 * (0.5 * max(width, 0.8) + 1);
}
//#else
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
@fragment fn fs(in: Corner) -> Painted {
  var out: Painted;
  out.color = final_color(in.color);
  //#if VALUES
  if (out.color.a <= 0) { discard; }
  //#end
  //#if DASHES
  let along = in.start + in.along + dpdx(in.along) * SAMPLES_X + dpdy(in.along) * SAMPLES_Y;
  out.samples = mask(vec4f(distance_to_dash(along.x, in.width), distance_to_dash(along.y, in.width), distance_to_dash(along.z, in.width), distance_to_dash(along.w, in.width)) < vec4f(0));
  //#end
  return out;
}
//#else
// The distance from `p` to the segment between `joint`, where it joins another one, and `other`.
fn distance_from_joint(p: vec2f, joint: vec2f, other: vec2f, other_joined: bool, half_width: f32) -> f32 {
  let length = distance(joint, other);
  let along = select(vec2f(1, 0), (other - joint) / length, length > 1e-4);
  let x = dot(p - joint, along);
  let y = abs(dot(p - joint, vec2f(-along.y, along.x)));
  if (x < 0) { return distance(p, joint); }
  return select(y, past_end(x - length, y, other_joined, half_width), x > length);
}

// Only the nearer of two joined segments draws a pixel. If both did, their soft edges would add up, and a line with more
// points would look thicker. Both compare the same numbers, so exactly one of the two draws.
fn neighbor_draws(in: Corner) -> bool {
  // The two segments get slightly different positions for the same pixel.
  let p = round(in.pixel * 16) / 16;
  let first = in.before_first.zw;
  let second = in.second_after.xy;
  let w = in.half_width;
  let joined = in.joined > vec2f(0.5);
  let far = in.neighbors.zw > vec2f(0.5);
  return (in.neighbors.x > 0.5 && distance_from_joint(p, first, second, joined.y, w) >= distance_from_joint(p, first, in.before_first.xy, far.x, w))
    || (in.neighbors.y > 0.5 && distance_from_joint(p, second, in.second_after.zw, far.y, w) < distance_from_joint(p, second, first, joined.x, w));
}

// The distance to the segment at places that lie `beyond` its end: round where the line goes on, and else as `cap` says.
fn past_end(beyond: f32, y: f32, joined: bool, half_width: f32) -> f32 {
  if (joined || plot.cap == 2) { return length(vec2f(beyond, y)); }
  if (plot.cap == 1) { return max(beyond, y); }
  return max(beyond + half_width, y);
}
fn distance_to_segment(x: f32, y: f32, in: Corner) -> f32 {
  if (x < 0) { return past_end(-x, y, in.joined.x > 0.5, in.half_width); }
  if (x > in.length) { return past_end(x - in.length, y, in.joined.y > 0.5, in.half_width); }
  return y;
}

// How much of the pixel the segment covers.
fn coverage(in: Corner) -> f32 {
  var edge = distance_to_segment(in.place.x, abs(in.place.y), in) - in.half_width;
  //#if DASHES
  edge = max(edge, distance_to_dash(in.start + in.place.x, 2 * in.half_width));
  //#end
  return in.weight * (1 - smoothstep(-0.70710678, 0.70710678, edge));
}

fn line_color(in: Corner) -> vec4f {
  //#if VALUES
  return final_color(vec4f(in.value));
  //#else
  return final_color(mix(color_at(in.point), color_at(in.point + 1), in.share));
  //#end
}

@fragment fn fs(in: Corner) -> Painted {
  var out: Painted;
  if (neighbor_draws(in)) { discard; }
  out.color = line_color(in);
  //#if PAINTED
  let along = 2 * in.place.x / max(in.length, 1e-6) - 1;
  let within = clamp(vec2f(along, in.place.y / in.half_width), vec2f(-1), vec2f(1));
  out.color = repaint(out.color, 1, in.at, within, in.point);
  //#end
  out.color.a *= coverage(in);
  //#if PRESENCE
  out.color.a *= presence_at(in.point);
  //#end
  if (out.color.a <= 0.001) { discard; }
  //#if NUMBERS
  if (out.color.a <= FAINT) { discard; }
  out.part = numbered(in.point);
  //#end
  paint(&out, out.color, in.at.z);
  return out;
}
//#end
//#end
