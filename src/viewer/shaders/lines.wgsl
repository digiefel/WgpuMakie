// A line is a rectangle for each of its segments, which is wide enough for its soft edges. The shader for the pixels
// computes how much of a pixel the segment covers.
//
//        ┌──────────────────────────────────────┐
//        │  ╭────────────────────────────────╮  │   round where the next segment joins,
//        │ (  •────────────────────────────•  ) │   and else as `cap` says
//        │  ╰────────────────────────────────╯  │
//        └──────────────────────────────────────┘
//             first point              second point

// A graphics card keeps the numbers of each corner until it has drawn the picture, so fewer of them make a long line faster. So a corner has
// only what the pixels need to compute the rest from, and it is the same for all of them.
//#if HARD
// An opaque line is the triangles of its segments, and the graphics card finds which of the four places in a pixel they cover.
struct Corner {
  @builtin(position) @invariant at: vec4f,
  @location(0) color: vec4f,
}
//#else
struct Corner {
  // Two shaders may draw the same piece, and both have to give a point the same depth.
  @builtin(position) @invariant at: vec4f,
  // The first and the second point in the picture, in pixels.
  @location(0) @interpolate(flat) ends: vec4f,
  @location(1) @interpolate(flat) point: u32,
  // `JOINED`, `COMPARED` and `GOES_ON`, once for the first point and once, moved by a bit, for the second one.
  @location(2) @interpolate(flat) flags: u32,
  //#if VALUES
  // The values at the two points, which the colormap turns into colors.
  @location(3) @interpolate(flat) values: vec2f,
  //#end
  //#if WIDTHS
  @location(4) @interpolate(flat) widths: vec2f,
  //#end
  // The point before the segment, and the one after it.
  @location(5) @interpolate(flat) around: vec4f,
}
//#end
// Another segment joins at the point.
const JOINED = 1u;
// Compare with that segment.
const COMPARED = 4u;
// Another one joins at the far end of that segment.
const GOES_ON = 16u;
fn has(flags: u32, flag: u32) -> bool { return (flags & flag) != 0; }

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

// In steps of a small part of a pixel, so that the rounding of numbers doesn't decide which places in a pixel are covered.
fn in_picture(clip: vec4f) -> vec2f { return scene.corner + round((vec2f(0.5, -0.5) * clip.xy / clip.w + 0.5) * scene.size * 1024) / 1024; }
fn direction(first: vec2f, second: vec2f) -> vec2f {
  let length = distance(first, second);
  return select(vec2f(1, 0), (second - first) / length, length > 1e-4);
}
// The width in pixels of a line that has the width `own` in Makie. A thinner line than `THINNEST` is drawn that wide, and fainter.
fn line_width(own: f32) -> f32 { return scene.px * plot.share_of_width * own; }
const THINNEST = 0.8;

@vertex fn vs(@builtin(vertex_index) corner: u32, @builtin(instance_index) piece: u32) -> Corner {
  //#if REVERSED
  return corner_of(select(position_count() - 1, position_count() / 2, plot.segments > 0) - 1 - piece, corner);
  //#else
  //#if LISTED
  //#if LAYERS
  // The nearest one first, so that the graphics card skips what it hides.
  return corner_of(list[list[0] - piece], corner);
  //#else
  return corner_of(listed(piece), corner);
  //#end
  //#else
  return corner_of(piece, corner);
  //#end
  //#end
}

fn corner_of(piece: u32, corner: u32) -> Corner {
  var out: Corner;
  out.at = NOWHERE;
  let segments = plot.segments > 0;
  let i = select(piece, 2 * piece, segments);
  //#if HARD
  //#else
  out.point = i;
  //#end
  if (!has_point(i32(i)) || !has_point(i32(i) + 1)) { return out; }
  let has_before = !segments && has_point(i32(i) - 1);
  let has_after = !segments && has_point(i32(i) + 2);

  let first = point_at(i);
  let second = point_at(i + 1);
  // Two corners at each place along the segment, one on each side: at the first point and then at the second one.
  //#if HARD
  let places = corner_count() / 4;
  //#else
  let places = 1u;
  //#end
  let at_second = (corner >> 1) >= places;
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
  //#if HARD
  //#else
  out.flags = select(0u, JOINED, has_before) | select(0u, 2 * JOINED, has_after);
  let before = to_clip(point_at(select(i, i - 1, has_before)));
  let after = to_clip(point_at(select(i + 1, i + 2, has_after)));
  // Compare with the neighbors, unless a point is behind the camera or each point has its own width.
  //#if WIDTHS
  let comparable = false;
  //#else
  let comparable = min(a.w, b.w) > 1e-5;
  //#end
  out.flags |= select(0u, COMPARED, comparable && has_before && before.w > 1e-5) | select(0u, 2 * COMPARED, comparable && has_after && after.w > 1e-5)
    | select(0u, GOES_ON, has_before && has_point(i32(i) - 2)) | select(0u, 2 * GOES_ON, has_after && has_point(i32(i) + 3));
  out.around = vec4f(in_picture(before), in_picture(after));
  //#end

  // A point behind the camera moves along the segment to just before it.
  if (a.w <= 1e-5 && b.w <= 1e-5) { return out; }
  if (a.w <= 1e-5) { a = mix(a, b, clamp((1e-4 - a.w) / max(b.w - a.w, 1e-6), 0, 1)); }
  else if (b.w <= 1e-5) { b = mix(b, a, clamp((1e-4 - b.w) / max(a.w - b.w, 1e-6), 0, 1)); }

  let from_px = in_picture(a);
  let to_px = in_picture(b);
  let along = direction(from_px, to_px);
  let across = vec2f(along.y, -along.x);
  let width = line_width(width_at(select(i, i + 1, at_second)));
  //#if HARD
  // How far the corner is from its point, along the segment and to its side, in halves of the width.
  let step = select(places - (corner >> 1), (corner >> 1) - places + 1, at_second);
  let is_round = select(has_before, has_after, at_second) || plot.cap == 2;
  let turn = 1.5707963 * f32(step - 1) / f32(places);
  var from_point = vec2f(sin(turn), cos(turn));
  if (!is_round) { from_point = vec2f(f32(plot.cap == 1), 1); }
  let reach = 0.5 * width * from_point;
  let color = mix(color_at(i), color_at(i + 1), share);
  out.color = color;
  //#else
  let reach = vec2f(0.5 * max(width, THINNEST) + 1);
  out.ends = vec4f(from_px, to_px);
  //#if VALUES
  out.values = vec2f(color_at(i).x, color_at(i + 1).x);
  //#end
  //#if WIDTHS
  out.widths = vec2f(width_at(i), width_at(i + 1));
  //#end
  //#end
  let pixel = mix(from_px, to_px, share) + along * select(-reach.x, reach.x, at_second) + across * side * reach.y;
  let place = vec2f(2, -2) * ((pixel - scene.corner) / scene.size - 0.5);
  out.at = vec4f(place, piece_depth(piece, picture_depth(mix(a.z / a.w, b.z / b.w, share), 1, 0.5 * plot.depth_shift), 1), 1);
  return out;
}

//#if HARD
// The end of a segment is a half circle where the next one joins, which takes more corners.
fn corner_count() -> u32 { return select(8u, 4u, plot.segments > 0 && plot.cap != 2); }
//#end

//#if TESTS
// Where the pieces are, for `hidden.wgsl`: around the two points of a segment. This reads each point once, which the corners of the
// rectangle would do four times.
const PIECE_CORNERS = 2u;
fn piece_count() -> u32 { return select(position_count() - 1, position_count() / 2, plot.segments > 0); }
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
  return 1.4143 * (0.5 * max(line_width(max(width_at(i), width_at(i + 1))), THINNEST) + 1);
}
//#else
//#if HARD
@fragment fn fs(in: Corner) -> Painted {
  var out: Painted;
  out.color = final_color(in.color);
  if (out.color.a <= 0) { discard; }
  out.color.a = 1;
  return out;
}
//#else
// A pixel of the segment.
struct Pixel {
  // In pixels: along the segment from its first point, and to its side.
  place: vec2f,
  along: vec2f,
  length: f32,
  // From 0 at the first point to 1 at the second one.
  share: f32,
  // Half of the width in pixels, and how much of its color a line keeps that is thinner than what is drawn.
  half_width: f32,
  weight: f32,
}
fn pixel_of(in: Corner) -> Pixel {
  var out: Pixel;
  let from_first = in.at.xy - in.ends.xy;
  out.along = direction(in.ends.xy, in.ends.zw);
  out.place = vec2f(dot(from_first, out.along), dot(from_first, vec2f(out.along.y, -out.along.x)));
  out.length = distance(in.ends.xy, in.ends.zw);
  out.share = clamp(out.place.x / max(out.length, 1e-6), 0, 1);
  //#if WIDTHS
  let width = line_width(mix(in.widths.x, in.widths.y, out.share));
  //#else
  let width = line_width(width_at(0));
  //#end
  out.half_width = 0.5 * max(width, THINNEST);
  out.weight = clamp(width / THINNEST, 0, 1);
  return out;
}

// The distance to the segment at places that lie `beyond` its end: round where the line goes on, and else as `cap` says.
fn past_end(beyond: vec4f, y: vec4f, joined: bool, half_width: f32) -> vec4f {
  if (joined || plot.cap == 2) { return sqrt(beyond * beyond + y * y); }
  if (plot.cap == 1) { return max(beyond, y); }
  return max(beyond + half_width, y);
}
fn distance_to_segment(x: vec4f, y: vec4f, pixel: Pixel, flags: u32) -> vec4f {
  let start = select(y, past_end(-x, y, has(flags, JOINED), pixel.half_width), x < vec4f(0));
  return select(start, past_end(x - pixel.length, y, has(flags, 2 * JOINED), pixel.half_width), x > vec4f(pixel.length));
}

// The distance from `p` to the segment between `joint`, where it joins another one, and `other`.
fn distance_from_joint(p: vec2f, joint: vec2f, other: vec2f, other_joined: bool, half_width: f32) -> f32 {
  let along = direction(joint, other);
  let x = dot(p - joint, along);
  let y = abs(dot(p - joint, vec2f(-along.y, along.x)));
  if (x < 0) { return distance(p, joint); }
  let beyond = x - distance(joint, other);
  return select(y, past_end(vec4f(beyond), vec4f(y), other_joined, half_width).x, beyond > 0);
}

// Only the nearer of two joined segments draws a pixel. If both did, their soft edges would add up, and a line with more
// points would look thicker. Both compare the same numbers, so exactly one of the two draws.
fn neighbor_draws(in: Corner, half_width: f32) -> bool {
  let p = in.at.xy;
  let first = in.ends.xy;
  let second = in.ends.zw;
  return (has(in.flags, COMPARED) && distance_from_joint(p, first, second, has(in.flags, 2 * JOINED), half_width) >= distance_from_joint(p, first, in.around.xy, has(in.flags, GOES_ON), half_width))
    || (has(in.flags, 2 * COMPARED) && distance_from_joint(p, second, in.around.zw, has(in.flags, 2 * GOES_ON), half_width) < distance_from_joint(p, second, first, has(in.flags, JOINED), half_width));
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

// How much of the pixel the segment covers.
fn coverage(pixel: Pixel, in: Corner) -> f32 {
  var edge = distance_to_segment(vec4f(pixel.place.x), vec4f(abs(pixel.place.y)), pixel, in.flags).x - pixel.half_width;
  //#if DASHES
  let start = select(lengths[in.point], 0, plot.segments > 0);
  edge = max(edge, distance_to_dash(start + pixel.place.x, 2 * pixel.half_width));
  //#end
  return pixel.weight * (1 - smoothstep(-0.70710678, 0.70710678, edge));
}

fn line_color(in: Corner, share: f32) -> vec4f {
  //#if VALUES
  return final_color(vec4f(mix(in.values.x, in.values.y, share)));
  //#else
  return final_color(mix(color_at(in.point), color_at(in.point + 1), share));
  //#end
}

@fragment fn fs(in: Corner) -> Painted {
  var out: Painted;
  let pixel = pixel_of(in);
  if (neighbor_draws(in, pixel.half_width)) { discard; }
  out.color = line_color(in, pixel.share);
  //#if PAINTED
  let within = vec2f(2 * pixel.share - 1, clamp(pixel.place.y / pixel.half_width, -1, 1));
  out.color = repaint(out.color, 1, in.at, within, in.point);
  //#end
  out.color.a *= coverage(pixel, in);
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
