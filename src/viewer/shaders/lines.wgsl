// A line is drawn as one strip of triangles for each segment, in one of two ways.
//
// `SOLID`: nothing shows through the line, or it has only separate segments without dashes, such as the lines of a grid. Its triangles have the shape of
// the segment with its round ends, and the graphics card finds which of the four places in a pixel they cover. Segments of an opaque line overlap where
// they join, which doesn't show:
//
//          3────────────────────────────5
//        ╱ │                            │ ╲       a segment and its corners in their order. A wider line has more corners, so that its
//      1   │                            │   7     ends look round. An end that `cap` cuts straight has only the corners 2 and 3,
//      0   │                            │   6     or 4 and 5.
//        ╲ │                            │ ╱
//          2────────────────────────────4
//
// Otherwise the line has transparency or dashes. Then each pixel gets a *share* of the color from 0 to 1: less than 1 at an edge, and 0 between two
// dashes. The segments share a joint in such a way that no pixel gets the color twice:
//
//      a gentle turn: both segments end at the same cut       a sharp turn: both have round ends, and each pixel belongs
//                                                             to the nearer one, on its side of the line that halves the angle
//           ┌──────────────┬──────────────┐
//           │  segment 1   │  segment 2   │                                    ╭───┬───╮
//           └──────────────┴──────────────┘                                    │ 1 │ 2 │
//                         cut                                                  │  ╱│╲  │
//                                                                              │ ╱   ╲ │

struct Corner {
  // Two shaders may draw the same piece, and both have to give a point the same depth.
  @builtin(position) @invariant at: vec4f,
  // The color, or the value that the colormap turns into the color.
  //#if VALUES
  @location(0) @interpolate(linear) color: f32,
  //#else
  @location(0) @interpolate(linear) color: vec4f,
  //#end
  //#if SOLID
  //#if NUMBERS
  @location(1) @interpolate(flat) point: u32,
  //#end
  //#else
  // How far the pixel is from the first point along the segment and to its side, and half of the line's width there, in pixels. Last comes the
  // place in the pattern of the dashes, counted in periods.
  @location(1) @interpolate(linear) within: vec4f,
  // Where the line stops: see `stop_at`. And how far the pixel is from the other ends of the segments before and after.
  @location(2) @interpolate(flat) before: vec3f,
  @location(3) @interpolate(flat) after: vec3f,
  @location(4) @interpolate(linear) until: vec2f,
  // The length of the segment.
  @location(5) @interpolate(flat) length: f32,
  @location(6) @interpolate(flat) point: u32,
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
  let a_shows = a.w > 1e-5;
  let b_shows = b.w > 1e-5;
  // A point behind the camera moves along the segment to just before it.
  if (!a_shows && !b_shows) { return out; }
  if (!a_shows) { a = mix(a, b, clamp((1e-4 - a.w) / max(b.w - a.w, 1e-6), 0, 1)); }
  else if (!b_shows) { b = mix(b, a, clamp((1e-4 - b.w) / max(a.w - b.w, 1e-6), 0, 1)); }

  let from_px = to_pixels(a);
  let to_px = to_pixels(b);
  let length = distance(from_px, to_px);
  let along = select(vec2f(1, 0), (to_px - from_px) / length, length > 1e-4);
  let across = vec2f(-along.y, along.x);
  let widths = scene.px * plot.share_of_width * vec2f(width_at(i), width_at(i + 1));
  //#if SOLID
  var width = select(widths.x, widths.y, at_second);
  //#if NUMBERS
  // The user can point at a thin line too.
  width = max(width, 1.5);
  out.point = i;
  //#end
  // How far the corner is from its point: away from the segment, and to its side.
  // The corners go around a circle with a corner at each side of the segment. Its halves are the two ends.
  let around = around_circle(select(corner, corner - 2, at_second), u32(plot.corners) - 2);
  let is_round = select(has_before, has_after, at_second) || plot.cap == 2;
  let reach = 0.5 * width * select(vec2f(f32(plot.cap == 1), 1), abs(around), is_round);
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
        if (dot(along, next) > 0.5) {
          let half_turn = normalize(along + next);
          ends[e] = joint + vec2f(-half_turn.y, half_turn.x) * side * wide / dot(half_turn, along);
          continue;
        }
        is_sharp[e] = true;
      }
    }
    ends[e] += across * side * wide + along * away * select(wide, 0.5 + past[e], is_straight[e]);
  }
  // In a tight turn the two cuts meet before the edge of the line, and the segment ends there.
  let gap = dot(ends[1] - ends[0], along);
  if (gap < 0) {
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
  let color = select(mix(color_at(i), color_at(i + 1), share), color_at(i + 1), share == 1);
  //#if VALUES
  out.color = color.x;
  //#else
  out.color = color;
  //#end
  // A graphics card rounds a corner to a small part of a pixel, such as 1/256. Tiny errors of the numbers must not decide in which direction, or
  // a line would change with its place in the frame. So this rounds first, and it leaves simple fractions, which are common, where they are.
  pixel = (floor(pixel * 256 + 0.37) + 0.25) / 256;
  //#if SOLID
  //#else
  out.point = i;
  out.length = length + past.x + past.y;
  let place = dot(pixel - from_px, along);
  out.within = vec4f(place + past.x, dot(pixel - from_px, across), mix(half.x, half.y, clamp(place / max(length, 1e-4), 0, 1)), 0);
  out.before = GOES_ON;
  out.after = GOES_ON;
  out.until = vec2f(1e6);
  if (is_straight.x) { out.before = stop_at(from_px - along * past.x, -along); }
  if (is_straight.y) { out.after = stop_at(to_px + along * past.y, along); }
  if (is_sharp[0]) {
    let next = (others[0] - from_px) / distance(others[0], from_px);
    out.before = halfway(from_px, next, along, 1);
    out.until.x = SHARP * dot(others[0] - pixel, next);
  }
  if (is_sharp[1]) {
    let next = (others[1] - to_px) / distance(others[1], to_px);
    out.after = halfway(to_px, next, -along, -1);
    out.until.y = SHARP * dot(others[1] - pixel, next);
  }
  //#if DASHES
  let period = max(0.5 * (widths.x + widths.y) * plot.pattern_length, 1e-4);
  out.within.w = fract(select(lengths[i], 0, segments) / period) + place / period;
  //#end
  //#end
  out.at = vec4f(2 * pixel / scene.size - 1, piece_depth(piece, mix(a.z / a.w, b.z / b.w, share), 1, 0.5 * plot.depth_shift), 1);
  return out;
}

//#if SOLID
//#else
// A straight line across the frame, where one end of the segment stops. `(x, y, 1)` times this is how far a pixel is behind it. It is at `joint`, and
// `direction` leads to what is behind. If it halves the angle between two segments, `direction` is longer than 1, so that each pixel gets the color
// from only one of the two.
fn stop_at(joint: vec2f, direction: vec2f) -> vec3f {
  var at = vec2f(joint.x, scene.size.y - joint.y);
  //#if UNDER
  // The texture of a large line begins at the corner of the scene.
  //#else
  at += scene.corner;
  //#end
  let across = vec2f(direction.x, -direction.y);
  return vec3f(across, -(across.x * at.x + across.y * at.y));
}
const GOES_ON = vec3f(0, 0, -1);
const SHARP = 1e5;

// The line that halves the angle between two segments, which go from `joint` in the directions `other` and `own`. The other one computes the same
// numbers with another sign. They are no simple fractions, so that no pixel lies exactly on the line, and `turn`, 1 or -1, gives those to one of the two.
fn halfway(joint: vec2f, other: vec2f, own: vec2f, turn: f32) -> vec3f {
  let line = stop_at(joint, other - own);
  return SHARP * vec3f(line.xy, line.z - turn * 0.00137);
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
  let half = in.within.z;
  let beyond = max(max(-in.within.x, in.within.x - in.length), 0);
  let away = sqrt(beyond * beyond + in.within.y * in.within.y);
  // How much of the pixel lies between the two edges.
  var share = clamp(half + 0.5 - away, 0, min(1, 2 * half));
  // A pixel behind the line that halves a turn belongs to the other segment, as far as that one goes.
  let at = vec3f(in.at.xy, 1);
  let behind = min(vec2f(dot(in.before, at), dot(in.after, at)), in.until);
  let shown = clamp(0.5 - behind, vec2f(0), vec2f(1));
  share *= shown.x * shown.y;
  //#if DASHES
  share *= clamp(0.5 - distance_to_dash(in.within.w, 2 * half), 0, 1);
  //#end
  return share;
}
//#end

@fragment fn fs(in: Corner) -> Painted {
  var out: Painted;
  var color = final_color(vec4f(in.color));
  //#if SOLID
  //#if VALUES
  if (color.a <= 0) { discard; }
  //#end
  //#if PRESENCE
  // It is the same for all segments of such a line.
  color.a *= presence_at(0);
  //#end
  //#else
  let share = share_of(in);
  var shown = 1.0;
  //#if HARD
  // Of the four places in the pixel, the line gets as many as its share. The others keep their depth, so that what is behind them still shows.
  out.samples = mask(vec4f(0.125, 0.375, 0.625, 0.875) < vec4f(share));
  //#else
  // A pixel without color counts too: see "Lines from the newest segment on" in `large.jl`.
  shown = share;
  color.a *= share;
  //#end
  //#if PAINTED
  //#if UNDER
  // The texture begins at the corner of the scene.
  let at = vec4f(in.at.xy + scene.corner, in.at.zw);
  //#else
  let at = in.at;
  //#end
  color = repaint(color, shown, at, clamp(vec2f(2 * in.within.x / max(in.length, 1e-4) - 1, in.within.y / max(in.within.z, 1e-4)), vec2f(-1), vec2f(1)), in.point);
  //#end
  //#if PRESENCE
  color.a *= presence_at(in.point);
  //#end
  //#end
  //#if NUMBERS
  out.part = numbered(in.point);
  //#end
  paint(&out, color, in.at.z);
  return out;
}
//#end
