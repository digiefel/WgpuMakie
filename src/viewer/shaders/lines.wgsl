// A line is drawn as one strip of triangles for each segment, in one of two ways.
//
// `SOLID`: an opaque line in 3D, with hard edges. The triangles have the shape of the segment with its round ends, and the graphics card finds which
// pixels they cover. With `gbaa`, each pixel saves where the edges of the line are, for `smooth.wgsl`. Segments overlap where they join, which doesn't show:
//
//          3────────────────────────────5
//        ╱ │                            │ ╲       a segment and its corners in their order. A wider line has more corners, so that its
//      1   │                            │   7     ends look round. An end that `cap` cuts straight has only the corners 2 and 3,
//      0   │                            │   6     or 4 and 5.
//        ╲ │                            │ ╱
//          2────────────────────────────4
//
// Any other line, such as one in 2D or a transparent one: each pixel gets a *share* of the color from 0 to 1: less than 1 at an edge, and 0 between two
// dashes. The segments share a joint in such a way that no pixel gets the color twice:
//
//      a gentle turn: both segments end at the same cut       a sharp turn: both have round ends, and each pixel belongs
//                                                             to the nearer one, on its side of the line that halves the angle
//           ┌──────────────┬──────────────┐
//           │  segment 1   │  segment 2   │                                    ╭───┬───╮
//           └──────────────┴──────────────┘                                    │ 1 │ 2 │
//                         cut                                                  │  ╱│╲  │
//                                                                              │ ╱   ╲ │

// The graphics card keeps these numbers for each corner, unless the program for the pixels doesn't use them. A line of a million points has 4 million
// corners, so each number less saves time.
struct Corner {
  // Two shaders may draw the same piece, and both have to give a point the same depth.
  @builtin(position) @invariant at: vec4f,
  // The color, or the value that the colormap turns into the color.
  //#if VALUES
  @location(6) @interpolate(linear) value: f32,
  //#else
  @location(0) @interpolate(linear) color: vec4f,
  //#end
  @location(1) @interpolate(flat) point: u32,
  //#if SOLID
  // From -1 at one edge of the line to 1 at the other.
  @location(2) @interpolate(linear) across: f32,
  //#else
  // How far the pixel is from the first point along the segment and to its side, and half of the line's width there, in pixels.
  //#if SAMPLES
  @location(2) @interpolate(linear, sample) within: vec3f,
  //#else
  @location(2) @interpolate(linear) within: vec3f,
  //#end
  // The length of the segment.
  @location(3) @interpolate(flat) length: f32,
  // Where the line stops at the first point and at the second one: see `halfway`.
  //#if SAMPLES
  @location(4) @interpolate(linear, sample) stops: vec4f,
  //#else
  @location(4) @interpolate(linear) stops: vec4f,
  //#end
  // At a sharp turn, where the pixel is seen from the joint: how far along the other segment and to its side, for both joints.
  //#if SAMPLES
  @location(7) @interpolate(linear, sample) beside: vec4f,
  //#else
  @location(7) @interpolate(linear) beside: vec4f,
  //#end
  // The cosine of the angle between the two segments at each joint, or -1 if the turn isn't sharp.
  @location(8) @interpolate(flat) angles: vec2f,
  // How long the other segments are.
  @location(9) @interpolate(flat) lengths: vec2f,
  //#if DASHES
  // The place in the pattern of the dashes, counted in periods.
  //#if SAMPLES
  @location(5) @interpolate(linear, sample) periods: f32,
  //#else
  @location(5) @interpolate(linear) periods: f32,
  //#end
  //#end
  //#end
}

// The points to draw. If a large line needs only some of its points, `list` has them: their count, and then their numbers.
fn point_count() -> u32 {
  //#if THINNED
  if (uses(THINNED)) { return list[0]; }
  //#end
  return position_count();
}
fn point_number(i: u32) -> u32 {
  //#if THINNED
  if (uses(THINNED)) { return list[1u + i]; }
  //#end
  return i;
}
fn point_at(i: u32) -> vec3f { return position_at(point_number(i)); }
fn has_point(i: i32) -> bool {
  return i >= 0 && i < i32(point_count()) && is_point(point_at(u32(i)));
}

fn piece_count() -> u32 { return select(point_count() - 1, point_count() / 2, plot.segments > 0); }

//#if TESTS
// Where the pieces are, for `hidden.wgsl`: around the two points of a segment. This reads each point once, which the corners of the
// rectangle would do four times.
const PIECE_CORNERS = 2u;
//#if BLOCKS
fn has_next_point() -> bool { return plot.segments == 0; }
// A connected segment shares its last point with the next group.
fn group_points(first: u32, end: u32) -> vec2u {
  if (plot.segments > 0) { return 2 * vec2u(first, end); }
  return vec2u(first, end + 1);
}
fn group_reach() -> vec3f { return vec3f(vec2f(1 + piece_reach(0)), 0); }
//#end
fn piece_corner(piece: u32, corner: u32) -> vec4f {
  let point = point_at(select(piece, 2 * piece, plot.segments > 0) + corner);
  // Far outside of the picture, so that `piece_reach` doesn't bring it back.
  if (!is_point(point)) { return vec4f(1e9, 1e9, 2, 1); }
  let at = to_clip(point);
  //#if MEASURES
  return vec4f(at.xy, picture_depth(at.z, at.w, 0.5 * plot.depth_shift), at.w);
  //#end
  if (!(at.w > 1e-5)) { return at; }
  //#if THINNED
  let layer_piece = point_number(select(piece, 2u * piece, plot.segments > 0));
  //#else
  let layer_piece = piece;
  //#end
  let depth = piece_depth(layer_piece, at.z / at.w, 1, 0.5 * plot.depth_shift);
  return vec4f(at.xy / at.w, depth, 1);
}
// A corner of the rectangle lies as far from its point along the segment as to its side.
fn piece_reach(piece: u32) -> f32 {
  let i = select(piece, 2 * piece, plot.segments > 0);
  let width = scene.px * plot.share_of_width * max(width_at(i), width_at(i + 1));
  return 1.4143 * (0.5 * max(width, 0.8) + 1);
}
fn is_out_of_view(piece: u32) -> bool { return false; }
//#else
@vertex fn vs(given: Given) -> Corner {
  return corner_of(drawn(given, given.instance, piece_count()), given.corner);
}

// The corner `i` of a polygon with `count` corners, an even number, around a circle with the radius 1. They come in pairs from left to right, one
// below and one above, so that they make a strip of triangles.
fn around_circle(i: u32, count: u32) -> vec2f {
  let angle = 6.2831853 * (f32(i >> 1) + 0.5) / f32(count);
  return vec2f(-cos(angle), (2 * f32(i & 1) - 1) * sin(angle));
}

//#if SOLID
//#else
// The direction of a line at a point whose two segments are much shorter than a pixel, `both` pixels together. A coordinate is only exact to about
// 1/10,000 of a pixel, so such a segment alone gives a wrong direction, and the cuts at its joints would leave holes. Points about a quarter of a pixel
// away give the right one. Near an end of the line, the points on one side are enough. The result is 0 if the segments are longer, or if the line turns
// before those points.
fn direction_at(point: u32, both: f32) -> vec2f {
  if (both > 0.125) { return vec2f(0); }
  let steps = i32(min(0.5 / max(both, 1e-4), 1000)) + 1;
  let i = i32(point);
  let before = to_clip(point_at(u32(select(i, i - steps, has_point(i - steps)))));
  let after = to_clip(point_at(u32(select(i, i + steps, has_point(i + steps)))));
  if (before.w <= 1e-5 || after.w <= 1e-5) { return vec2f(0); }
  let away = to_pixels(after) - to_pixels(before);
  let far = length(away);
  return select(vec2f(0), away / far, far > 0.125 && far < 2);
}
//#end

fn corner_of(piece: u32, corner: u32) -> Corner {
  var out: Corner;
  out.at = NOWHERE;
  let segments = plot.segments > 0;
  let i = select(piece, 2 * piece, segments);
  if (!has_point(i32(i)) || !has_point(i32(i) + 1)) { return out; }
  let p0 = point_number(i);
  let p1 = point_number(i + 1u);
  let has_before = !segments && has_point(i32(i) - 1);
  let has_after = !segments && has_point(i32(i) + 2);
  out.point = p0;

  let first = position_at(p0);
  let second = position_at(p1);
  if (!is_point(first) || !is_point(second)) { return out; }
  // First come the corners at the first point and then those at the second one, each pair on both sides.
  //#if SOLID
  let at_second = 2 * corner >= u32(plot.corners);
  //#else
  let at_second = corner >= 2u;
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

  if (shows_nothing(color_at(p0)) && shows_nothing(color_at(p1))) { return out; }
  //#if SOLID
  //#if VALUES
  if (plot.nan_color.a <= 0 && (!(color_at(p0).x == color_at(p0).x) || !(color_at(p1).x == color_at(p1).x))) { return out; }
  //#end
  //#end

  var a = to_clip(first);
  var b = to_clip(second);
  let a_shows = a.w > 1e-5;
  let b_shows = b.w > 1e-5;
  // A point behind the camera moves along the segment to just before it.
  if (!a_shows && !b_shows) { return out; }
  if (!a_shows) { a = mix(a, b, clamp((1e-4 - a.w) / max(b.w - a.w, 1e-6), 0, 1)); }
  else if (!b_shows) { b = mix(b, a, clamp((1e-4 - b.w) / max(a.w - b.w, 1e-6), 0, 1)); }

  let from_px = to_pixels(a);
  let to_px = to_pixels(b);
  let length = distance(from_px, to_px);
  var along = select(vec2f(1, 0), (to_px - from_px) / length, length > 1e-4);
  var across = vec2f(-along.y, along.x);
  let widths = scene.px * plot.share_of_width * vec2f(width_at(p0), width_at(p1));
  //#if SOLID
  let own_width = select(widths.x, widths.y, at_second);
  var width = own_width;
  //#if SAMPLES
  //#else
  // A line thinner than a pixel misses the centers of some pixels, which would leave holes in it. So it is drawn a pixel wide, and its edges say that it covers less.
  if (width > 0) { width = max(width, 1); }
  //#end
  //#if NUMBERS
  // The user can point at a thin line too.
  width = max(width, 1.5);
  //#end
  // How far the corner is from its point: away from the segment, and to its side.
  // The corners go around a circle with a corner at each side of the segment. Its halves are the two ends.
  let around = around_circle(select(corner, corner - 2, at_second), u32(plot.corners) - 2);
  let is_round = select(has_before, has_after, at_second) || plot.cap == 2;
  var reach = 0.5 * width * select(vec2f(f32(plot.cap == 1), 1), abs(around), is_round);
  out.across = side * reach.y / max(0.5 * own_width, 1e-4);
  var pixel = mix(from_px, to_px, share) + along * select(-reach.x, reach.x, at_second) + across * side * reach.y;
  //#else
  // A point that comes twice leaves its joint to the segments around it.
  if (length <= 1e-4 && (has_before || has_after)) { return out; }
  let half = 0.5 * widths;
  // The corners on this side at both ends. The edge of the line is soft, so it reaches half a pixel farther.
  var ends = array<vec2f, 2>(from_px, to_px);
  // The other end of the segment before, and of the one after.
  var others = array<vec2f, 2>();
  var is_sharp = array<bool, 2>();
  // The direction of the line at both ends, for a segment much shorter than a pixel.
  var directions = array<vec2f, 2>();
  // A straight end stops at its point, or half a line width past it.
  let is_straight = vec2<bool>(!has_before && plot.cap != 2, !has_after && plot.cap != 2);
  let past = select(vec2f(0), half * plot.cap, is_straight);
  for (var e = 0u; e < 2; e++) {
    let joint = ends[e];
    let wide = half[e] + 0.5;
    let away = select(-1.0, 1.0, e == 1);
    if (select(has_before && a_shows, has_after && b_shows, e == 1)) {
      let other = to_clip(point_at(select(i - 1, i + 2, e == 1)));
      if (other.w > 1e-5) {
        others[e] = to_pixels(other);
        let next = select(along, away * (others[e] - joint) / max(distance(others[e], joint), 1e-6), distance(others[e], joint) > 1e-4);
        // Both segments at the joint have to end at the same cut, or a hole stays between them. The compiler of Windows gives wrong numbers if the two kinds
        // of cut leave the loop in two places.
        let forward = direction_at(select(i, i + 1, e == 1), length + distance(others[e], joint));
        let is_tiny = dot(along, forward) > 0.5 && dot(next, forward) > 0.5;
        if (is_tiny || dot(along, next) > 0.5) {
          let cut = select(normalize(along + next), forward, is_tiny);
          ends[e] = joint + vec2f(-cut.y, cut.x) * side * wide / select(dot(cut, along), 1, is_tiny);
          directions[e] = select(vec2f(0), forward, is_tiny);
          continue;
        }
        is_sharp[e] = true;
      }
    }
    ends[e] += across * side * wide + along * away * select(wide, 0.5 + past[e], is_straight[e]);
  }
  if (any(directions[0] != vec2f(0)) && any(directions[1] != vec2f(0))) {
    along = normalize(directions[0] + directions[1]);
    across = vec2f(-along.y, along.x);
  }
  // In a tight turn the two cuts meet before the edge of the line, and the segment ends there. If they cross by less than the 1/256 of a pixel to which
  // a graphics card rounds, it can be only a rounded number, and ending there would leave a hole.
  let gap = dot(ends[1] - ends[0], along);
  if (gap < -1.0 / 256) {
    let until = length / (length - gap);
    ends[0] = mix(from_px, ends[0], until);
    ends[1] = mix(to_px, ends[1], until);
  }
  //#if CUT
  if (shown.x > 0) { ends[0] = mix(from_px, to_px, shown.x) + across * side * (mix(half.x, half.y, shown.x) + 0.5); }
  if (shown.y < 1) { ends[1] = mix(from_px, to_px, shown.y) + across * side * (mix(half.x, half.y, shown.y) + 0.5); }
  //#end
  var pixel = select(ends[0], ends[1], at_second);
  //#end
  // Two shaders may round `mix` differently, but both have to give the end of a segment the same color.
  let color = select(mix(color_at(p0), color_at(p1), share), color_at(p1), share == 1);
  //#if VALUES
  out.value = color.x;
  //#else
  out.color = color;
  //#end
  // A graphics card rounds a corner to a small part of a pixel, such as 1/256. Tiny errors of the numbers must not decide in which direction, or
  // a line would change with its place in the frame. So this rounds first, and it leaves simple fractions, which are common, where they are.
  pixel = (floor(pixel * 256 + 0.37) + 0.25) / 256;
  //#if SOLID
  //#else
  out.length = length + past.x + past.y;
  let place = dot(pixel - from_px, along);
  out.within = vec3f(place + past.x, dot(pixel - from_px, across), mix(half.x, half.y, clamp(place / max(length, 1e-4), 0, 1)));
  out.stops = vec4f(-1);
  out.angles = vec2f(-1);
  if (is_straight.x) { out.stops = vec4f(dot(from_px - pixel, along) - past.x, 1, out.stops.zw); }
  if (is_straight.y) { out.stops = vec4f(out.stops.xy, dot(pixel - to_px, along) - past.y, 1); }
  if (is_sharp[0]) { out.stops = vec4f(halfway(pixel - from_px, others[0] - from_px, along, 1), out.stops.zw);
    let next = normalize(others[0] - from_px);
    out.beside = vec4f(dot(pixel - from_px, next), dot(pixel - from_px, vec2f(-next.y, next.x)), out.beside.zw);
    out.angles.x = dot(next, along);
    out.lengths.x = distance(others[0], from_px);
  }
  if (is_sharp[1]) { out.stops = vec4f(out.stops.xy, halfway(pixel - to_px, others[1] - to_px, -along, -1));
    let next = normalize(others[1] - to_px);
    // Seen from this joint, the own segment goes the other way, so its side has the other sign.
    out.beside = vec4f(out.beside.xy, dot(pixel - to_px, next), -dot(pixel - to_px, vec2f(-next.y, next.x)));
    out.angles.y = dot(next, -along);
    out.lengths.y = distance(others[1], to_px);
  }
  //#if DASHES
  let period = max(0.5 * (widths.x + widths.y) * plot.pattern_length, 1e-4);
  out.periods = fract(select(lengths[i], 0, segments) / period) + place / period;
  //#end
  //#end
  //#if THINNED
  let layer_piece = p0;
  //#else
  let layer_piece = piece;
  //#end
  out.at = vec4f(2 * pixel / scene.size - 1, piece_depth(layer_piece, mix(a.z / a.w, b.z / b.w, share), 1, 0.5 * plot.depth_shift), 1);
  return out;
}

//#if SOLID
//#else
// In a sharp turn, a pixel belongs to the segment on its side of the line that halves the angle. `at` is the place of the pixel seen from the joint, and
// the segments go from there to `other` and in the direction `own`. The first number is above 0 on the other side of the line, and the second one
// as far as the other segment goes. The other segment computes the same first number with another sign, and it is large, so exactly one of the
// two gets the pixel. The line has a small distance from the joint, or some pixels would lie on it. `turn` is 1 for one of the segments and -1 for the other.
fn halfway(at: vec2f, other: vec2f, own: vec2f, turn: f32) -> vec2f {
  let next = other / length(other);
  return 1e5 * vec2f(dot(at, next - own) - turn * 0.00137, dot(other - at, next));
}

//#if DASHES
// The distance to the nearest dash in pixels, negative inside it. `pattern` holds it in line widths, at places evenly spread over one period.
// TODO: GLMakie also moves the dashes next to a joint so that the joint lies in a dash.
fn distance_to_dash(periods: f32, width: f32) -> f32 {
  let count = pattern_count();
  let at = fract(periods) * f32(count) + f32(count) - 0.5;
  let place = u32(at);
  let i = select(place, place - count, place >= count);
  return width * mix(pattern_at(i), pattern_at(select(i + 1, 0, i + 1 == count)), fract(at));
}
//#end

fn share_of(in: Corner) -> f32 {
  var half = in.within.z;
  // With hard edges, a line thinner than a pixel would have holes: see `corner_of`. In a shader for one plot, `uses` is true for every feature, so it
  // has to stand between `#if` and `#end`.
  var is_hard = plot.hard_edges > 0;
  //#if HARD
  is_hard = is_hard || uses(HARD);
  //#end
  if (is_hard && half > 0) {
    //#if SAMPLES
    half = max(half, 0.25);
    //#else
    half = max(half, 0.5);
    //#end
  }
  let beyond = max(max(-in.within.x, in.within.x - in.length), 0);
  let away = sqrt(beyond * beyond + in.within.y * in.within.y);
  // How much of the pixel lies between the two edges. Below 0, it lies outside.
  var covered = min(half + 0.5 - away, min(1, 2 * half));
  // At a sharp turn the pixel gets its color from the nearer segment only, so it also counts what the other one covers of it.
  for (var e = 0; e < 2; e++) {
    let angle = in.angles[e];
    if (angle <= -1 || covered <= 0) { continue; }
    let within = clamp(in.beside[2 * e] + 0.5, 0, 1) * clamp(in.lengths[e] - in.beside[2 * e] + 0.5, 0, 1);
    let other = in.beside[2 * e + 1];
    let more = within * clamp(half + 0.5 - abs(other), 0, min(1, 2 * half));
    // What both cover, if they were parallel. At a right angle, they cover parts that don't depend on each other.
    let both = max(min(min(in.within.y, other) + half, 0.5) - max(max(in.within.y, other) - half, -0.5), 0);
    covered = mix(covered + more - covered * more, covered + more - min(both, min(covered, more)), max(angle, 0));
  }
  let shown = clamp(0.5 - min(in.stops.xz, in.stops.yw), vec2f(0), vec2f(1));
  if (plot.hard_edges > 0) {
    var outside = half - away < 0 || any(min(in.stops.xz, in.stops.yw) > vec2f(0));
    //#if DASHES
    outside = outside || distance_to_dash(in.periods, 2 * half) > 0;
    //#end
    return select(1.0, 0.0, outside);
  }
  //#if UNDER
  // A pixel at the corner of the segment, or on the side of the next one, keeps a trace of the color: see "Plots from the newest piece on" in `large.jl`.
  var share = max(covered * shown.x * shown.y, 1.0 / 256);
  //#else
  var share = max(covered * shown.x * shown.y, 0);
  //#end
  //#if DASHES
  share *= clamp(0.5 - distance_to_dash(in.periods, 2 * half), 0, 1);
  //#end
  return share;
}
//#if EDGES
// Where the edges of a line with dashes are: at its sides, or at the end of a dash if that is nearer.
fn edges_of_dashes(in: Corner) -> f32 {
  let across = in.within.y / max(in.within.z, 1e-4);
  let sides = edges_across(across, dpdx(across), dpdy(across));
  let inside = -distance_to_dash(in.periods, 2 * in.within.z);
  let ends = edges_from_distance(inside, vec2f(dpdx(inside), dpdy(inside)));
  return select(sides, ends, inside < in.within.z - abs(in.within.y));
}
//#end
//#end

@fragment fn fs(in: Corner) -> Painted {
  var out: Painted;
  //#if EDGES
  //#if SOLID
  let edges = edges_across(in.across, dpdx(in.across), dpdy(in.across));
  //#else
  let edges = edges_of_dashes(in);
  //#end
  //#end
  var given: vec4f;
  //#if VALUES
  if (uses(VALUES)) { given = vec4f(in.value); }
  //#else
  if (lacks(VALUES)) { given = in.color; }
  //#end
  var color = final_color(given_color(given));
  //#if SOLID
  //#else
  var share = share_of(in);
  //#if HARD
  if (uses(HARD)) { if (share < 0.5) { discard; } share = 1; }
  //#end
  color.a *= share;
  //#if PAINTED
  color = repaint(color, share, in.at, clamp(vec2f(2 * in.within.x / max(in.length, 1e-4) - 1, in.within.y / max(in.within.z, 1e-4)), vec2f(-1), vec2f(1)), in.point);
  //#end
  //#end
  color.a *= presence_at(in.point);
  //#if NUMBERS
  out.part = numbered(in.point);
  //#else
  //#if SOLID
  //#else
  //#if UNDER
  //#else
  // A pixel beside the line stays as it is. Otherwise `smooth.wgsl` would take it for a soft edge, and leave the edge of a mesh there jagged.
  if (color.a <= 0.001) { discard; }
  //#end
  //#end
  //#end
  paint(&out, color, in.at.z);
  //#if EDGES
  out.color.a = edges;
  //#end
  return out;
}
//#end
