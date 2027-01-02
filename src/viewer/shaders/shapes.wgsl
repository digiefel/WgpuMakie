// A marker with hard edges is drawn as the triangles that fill its shape: two for a square, and those of `triangles` for any other shape with straight
// sides, such as a hexagon (see `is_soft` in `large.jl`). The graphics card finds which pixels they cover, so the shader for the pixels only has to give the
// color.
//
// Any other marker, such as a circle or one with a stroke, and a letter are a rectangle at a point. The shader for the pixels computes what the shape
// covers: from a formula, as for a circle, or from the curves of its outline.
//
// A place in the rectangle is `uv`, from (0, 0) at its top left to (1, 1) at its bottom right.

//#if SOLID
struct Corner {
  @builtin(position) @invariant at: vec4f,
  @location(0) @interpolate(flat) color: vec4f,
  // From -1 at one side of a square to 1 at the other. In a triangle, how near the pixel is to each corner, from 0 to 1, or 1
  // everywhere if the side across from the corner lies inside of the shape.
  @location(1) within: vec3f,
}
//#else
struct Corner {
  @builtin(position) @invariant at: vec4f,
  //#if SAMPLES
  @location(0) @interpolate(perspective, sample) uv: vec2f,
  //#else
  @location(0) uv: vec2f,
  //#end
  @location(1) @interpolate(flat) piece: u32,
  // The size of the rectangle in pixels.
  @location(2) @interpolate(flat) pixels: vec2f,
  //#if WRITTEN
  // Where the letter comes in its text, from 0 to 1.
  @location(3) @interpolate(flat) late: f32,
  //#end
  //#if ROUND
  @location(3) @interpolate(flat) color: vec4f,
  // The center in the picture, in pixels, and 1 / the radius along x and along y.
  @location(4) @interpolate(flat) circle: vec4f,
  //#end
}
//#end

fn turn(q: vec4f, v: vec3f) -> vec3f { return v + 2 * cross(q.xyz, cross(q.xyz, v) + q.w * v); }
// From the directions of the marker to those of its space.
fn turned(q: vec4f, v: vec3f) -> vec3f {
  let own = select(v, (plot.model * vec4f(v, 0)).xyz, plot.transform_marker > 0);
  return turn(q, own);
}

@vertex fn vs(given: Given) -> Corner {
  //#if COUNTS
  let i = given.instance;
  let place = i % (SQUARE_AFTER + 1);
  is_square = place == SQUARE_AFTER;
  return corner_of(drawn(given, SQUARE_AFTER * (i / (SQUARE_AFTER + 1)) + place % SQUARE_AFTER, position_count()), given.corner);
  //#else
  return corner_of(drawn(given, given.instance, position_count()), given.corner);
  //#end
}

//#if COUNTS
// ## Where a marker counts
//
// If each marker is drawn under those before it, a pixel has a counter and takes no more markers once that is at 0: see "Plots from the newest piece on" in
// `large.jl`. But around a circle, its rectangle has pixels that show nothing or little of it, and these can't count. So after every two markers, the graphics
// card draws a square inside of the first one. It has no color, and only squares count:
//
//     instance     0          1          2                  3          4          5
//     draws        marker 0   marker 1   square in 0        marker 2   marker 3   square in 2
//     corners      clockwise  clockwise  counterclockwise   clockwise  clockwise  counterclockwise
//
// The graphics card tells them apart by the direction of their corners. With fewer squares, a pixel is full only after more markers, and with more of them, the
// squares take longer than that saves. A shader that uses `discard` for the empty pixels needs no squares, but then the graphics card runs it for each marker on a
// full pixel. Milliseconds for a frame of circles of 9 pixels with the opacity 0.3, 2560 x 1440 pixels and an M1 Pro:
//
//                                                       a square after every marker   2 markers   4 markers   8 markers
//     1,000,000 in a cloud                                        12.7                   11.8        10.9        10.7
//     100,000 in a cloud, with an axis and an opaque box           2.4                    2.8         3.7         4.6
//     1,000,000 along a noisy curve in a plane                    10.3                    7.6         7.1         6.8
//     1,000,000 at random places in a plane                       17.8                   17.5        17.1        16.3
const SQUARE_AFTER = 2u;
var<private> is_square: bool;
//#end

fn corner_of(i: u32, number: u32) -> Corner {
  var corner = number;
  var out: Corner;
  out.at = NOWHERE;
  //#if LISTED
  if (i == DROPPED) { return out; }
  //#end
  //#if WRITTEN
  out.late = f32(i) / f32(position_count());
  //#end
  let point = position_at(i);
  if (!is_point(point)) { return out; }
  //#if CUT
  // A clip plane keeps the whole marker of a point or leaves it out.
  for (var k = 0u; k < clip_planes_count(); k++) {
    if (inside_plane(point, k) < 0) { return out; }
  }
  //#end

  let size = plot.scale.xy * size_at(i);
  if (any(abs(size) < vec2f(1e-9))) { return out; }
  let markerspace = scene.to_clip[u32(plot.markerspace)];
  var place = plot.model * vec4f(point, 1);
  if (plot.markerspace != plot.space) {
    place = scene.from_clip[u32(plot.markerspace)] * (scene.to_clip[u32(plot.space)] * place);
  }
  let shift = plot.scale * marker_offset_at(i);
  let moved = select(shift, (plot.model * vec4f(shift, 0)).xyz, plot.transform_marker > 0);
  let base = markerspace * vec4f(place.xyz / place.w + moved, 1);
  let q = normalize(rotation_at(i));
  let right = markerspace * vec4f(turned(q, vec3f(1, 0, 0)), 0);
  let up = markerspace * vec4f(turned(q, vec3f(0, 1, 0)), 0);
  // A marker `FastPixel()` always has its center at its point.
  let middle = select(plot.scale.xy * (offset_at(i) + 0.5 * size_at(i)), vec2f(0), plot.shape == 6);
  let center = base + right * middle.x + up * middle.y;

  //#if COUNTS
  // A marker that is mirrored has its corners in the opposite order.
  let is_mirrored = (right.x * up.y - right.y * up.x) * size.x * size.y < 0;
  corner ^= select(0u, 1u, is_mirrored == is_square);
  //#end
  // Where the corner is, from the center of the marker, as a share of its size.
  let side = vec2f(f32(corner >> 1), f32(1 - (corner & 1)));
  var local: vec2f;
  // How many pixels a step of 1 to the right and up is, near the center.
  let right_px = 0.5 * scene.size * (right.xy - center.xy / center.w * right.w) / center.w;
  let up_px = 0.5 * scene.size * (up.xy - center.xy / center.w * up.w) / center.w;
  let pixels = abs(size) * max(vec2f(length(right_px), length(up_px)), vec2f(1e-6));
  //#if SOLID
  out.color = final_color(color_at(i));
  if (out.color.a <= 0) { return out; }
  local = plot.filled * (side - 0.5);
  out.within = vec3f(2 * side - 1, 0);
  if (plot.shape == 3) {
    local = vec2f(-0.5, 0.5) + vec2f(1, -1) * triangles_at(corner).xy;
    let lies_inside = (vec3u(u32(triangles_at(corner).z)) & vec3u(1, 2, 4)) > vec3u(0);
    out.within = select(vec3f(0), vec3f(1), lies_inside | (vec3u(corner % 3) == vec3u(0, 1, 2)));
  }
  //#else
  out.piece = i;
  out.pixels = pixels;
  //#if ROUND
  // All pixels of the circle have one color, and it has no soft edge, so its rectangle needs no room around it.
  out.color = final_color(color_at(i));
  if (out.color.a <= 0) { return out; }
  out.circle = vec4f(scene.corner + (vec2f(0.5, -0.5) * center.xy / center.w + 0.5) * scene.size, 2 / (plot.filled * pixels));
  let room = vec2f(0);
  //#else
  // The room around the shape for its soft edge, which ends at 0.7071 pixels (see `soft_step`), its stroke and its glow.
  var room = vec2f(0.7072 + scene.px * (max(plot.strokewidth, 0) + plot.glowwidth));
  if (plot.shape == 6) { room = vec2f(0); }
  //#if WRITTEN
  // The line of the pen: see `written`.
  room += 0.02 * out.pixels.y;
  //#end
  //#end
  //#if CURVES
  if (uses(CURVES)) {
    // The rectangle fits the outline tightly. That of a letter has less than half the pixels of the rectangle that Makie gives it.
    var box = vec4f(0, 0, 1, 1);
    //#if TESTS
    //#else
    let outline = u32(outline_at(i));
    if (curve_at(outline) == 0) { return out; }
    //#if PAINTED
    //#else
    box = vec4f(curve_at(outline + 1), curve_at(outline + 2), curve_at(outline + 3), curve_at(outline + 4));
    //#end
    //#end
    out.uv = mix(box.xy - room / out.pixels, box.zw + room / out.pixels, vec2f(side.x, 1 - side.y));
    local = vec2f(out.uv.x - 0.5, 0.5 - out.uv.y);
  }
  //#else
  if (lacks(CURVES)) {
    // The rectangle fits the shape tightly, which leaves fewer empty pixels: with many markers above each other, that halves the time. The
    // graphics card rounds the corners to a small part of a pixel, so on another rectangle the edge of the shape can cover other pixels.
    local = (side - 0.5) * (plot.filled + 2 * room / out.pixels);
    //#if COUNTS
    // The largest square inside of a circle. With 0.8 of the diameter and not 0.71, its corners stick out, and a smooth dense curve gets holes again. The
    // marker with shape 4, a small triangle, is rare and doesn't count.
    if (is_square) {
      let share = select(select(0.7071, 1.0, plot.shape == 1 || plot.shape == 6), 0.0, plot.shape == 4);
      local = (side - 0.5) * plot.filled * share;
      out.pixels = vec2f(0);
    }
    //#end
    out.uv = 0.5 + vec2f(local.x, -local.y);
  }
  //#end
  //#end
  out.at = center + right * local.x * size.x + up * local.y * size.y;
  if (plot.shape == 6) {
    // The same pixels as in `pixels.wgsl`.
    let sides = whole_sides(pixels);
    let to = first_pixel(center, sides) + sides * vec2f(side.x, 1 - side.y);
    out.at = vec4f((2 * to / scene.size - 1) * vec2f(1, -1) * center.w, center.zw);
  }
  out.at.z = piece_depth(i, out.at.z, out.at.w, plot.depth_shift);
  return out;
}

//#if TESTS
// Where the pieces are, for `hidden.wgsl`.
const PIECE_CORNERS = 4u;
//#if BLOCKS
fn has_next_point() -> bool { return false; }
fn group_points(first: u32, end: u32) -> vec2u { return vec2u(first, end); }
// A rotation can turn any corner towards the edge of the view. Works for both pixel-space and orthographic data-space markers.
fn group_reach() -> vec2f {
  let shift = length(plot.scale * plot.marker_offset);
  let size = length(plot.scale.xy * plot.offset) + length(plot.scale.xy * plot.size);
  let room = 2 + scene.px * (max(plot.strokewidth, 0) + max(plot.glowwidth, 0));
  let cam = transpose(scene.to_clip[u32(plot.markerspace)]);
  return 0.5 * scene.size * (shift + size) * vec2f(length(cam[0].xyz), length(cam[1].xyz)) + 2 * room;
}
fn group_depth_reach() -> f32 {
  let shift = length(plot.scale * plot.marker_offset);
  let size = length(plot.scale.xy * plot.offset) + length(plot.scale.xy * plot.size);
  let cam = transpose(scene.to_clip[u32(plot.markerspace)]);
  return 0.5 * (shift + size) * length(cam[2].xyz);
}
//#end
fn piece_count() -> u32 { return position_count(); }
fn piece_corner(piece: u32, corner: u32) -> vec4f { return corner_of(piece, corner).at; }
fn piece_reach(piece: u32) -> f32 { return 0; }
// Whether the marker surely lies outside of the scene, from its point and how far it can reach. After a zoom that holds for most markers, and is found faster than their corners.
fn is_out_of_view(piece: u32) -> bool {
  let at = to_clip(position_at(piece));
  let camera = transpose(scene.to_clip[u32(plot.markerspace)]);
  let reach = length(plot.scale) * (length(marker_offset_at(piece)) + length(offset_at(piece)) + length(size_at(piece)));
  // The stroke, the glow and the soft edge.
  let room = 2 * (2 + scene.px * (max(plot.strokewidth, 0) + plot.glowwidth)) / scene.size;
  let edge = at.w * (1 + room + reach * vec2f(length(camera[0].xyz), length(camera[1].xyz)));
  // In perspective, the size of a marker in the units of the data depends on its corners.
  return plot.transform_marker == 0 && all(camera[3].xyz == vec3f(0)) && at.w > 1e-5 && any(abs(at.xy) > edge);
}
fn center_at(piece: u32) -> vec4f {
  if (is_out_of_view(piece)) { return vec4f(0); }
  let corner = corner_of(piece, 0);
  let a = corner.at;
  let b = piece_corner(piece, 3);
  if (!(a.w > 1e-5)) { return vec4f(0); }
  // Many markers in one pixel, each smaller than a pixel, cover more of it together than a few of them do.
  if (min(corner.pixels.x, corner.pixels.y) * plot.filled < 2) { return vec4f(0); }
  let place = (vec2f(0.25, -0.25) * (a.xy + b.xy) / a.w + 0.5) * scene.size;
  return vec4f(place, a.z / a.w, 1);
}
//#else
//#if SOLID
@fragment fn fs(in: Corner) -> Painted {
  var out: Painted;
  out.color = in.color;
  //#if EDGES
  if (plot.shape != 3) { out.color.a = edges_of_square(in.within.xy, dpdx(in.within.xy), dpdy(in.within.xy)); }
  else { out.color.a = edges_of_triangle(in.within, dpdx(in.within), dpdy(in.within)); }
  //#else
  out.color.a = 1;
  //#end
  return out;
}
//#else
//#if CURVES
fn curve_at(i: u32) -> f32 { return outlines_at(i); }
fn filled(in: Corner, uv: vec2f, pixel: vec2f) -> f32 {
  return covered_share(u32(outline_at(in.piece)), uv - 0.5 * pixel, pixel);
}
// How far a place lies inside of the outline, in pixels, negative outside. The outline covers this `share` of the pixel.
fn inside_outline(in: Corner, uv: vec2f, share: f32) -> f32 {
  var inside = share - 0.5;
  //#if RIM
  if (uses(RIM)) {
    let far = distance_to_outline(u32(outline_at(in.piece)), uv, in.pixels);
    inside = select(-far, far, share > 0.5);
  }
  //#end
  return inside;
}
//#else
// How far a place lies inside of a shape with a formula, in pixels, negative outside.
fn inside_formula(in: Corner, uv: vec2f) -> f32 {
  let half = 0.5 * plot.filled * in.pixels;
  let p = (uv - 0.5) * in.pixels;
  // DirectX's compiler wants one `return` after the `switch`, none inside.
  var inside: f32;
  switch u32(plot.shape) {
    case 1, 6 {
      let d = abs(p) - half;
      inside = -(length(max(d, vec2f(0))) + min(max(d.x, d.y), 0));
    }
    // A rectangle with round corners, of 0.2 of its size.
    case 2 {
      let radius = 0.4 * min(half.x, half.y);
      let d = abs(p) - half + radius;
      inside = radius - length(max(d, vec2f(0))) - min(max(d.x, d.y), 0);
    }
    case 4 {
      let size = 2 * min(half.x, half.y);
      let q = p / size;
      let sides = 1.4142135 * vec2f(q.x - q.y, q.x + q.y);
      inside = -max(max(abs(sides.x), abs(sides.y)) - 0.35355338, q.y) * size;
    }
    // A circle, or an ellipse if the marker is wider than high. The nearest point of an ellipse is found by Newton's
    // method. See https://iquilezles.org/articles/ellipsedist.
    default {
      if (abs(half.x - half.y) < 0.01) {
        inside = half.x - length(p);
        break;
      }
      let place = abs(p);
      let q = half * (place - half);
      var angle = normalize(select(vec2f(1, 0.01), vec2f(0.01, 1), q.x < q.y));
      for (var step = 0; step < 5; step++) {
        let on = half * angle;
        let along = half * vec2f(-angle.y, angle.x);
        let a = dot(place - on, along);
        let c = dot(place - on, on) + dot(along, along);
        let b = sqrt(max(c * c - a * a, 0));
        angle = vec2f(angle.x * b - angle.y * a, angle.y * b + angle.x * a) / c;
      }
      let far = length(place - half * angle);
      inside = select(far, -far, dot(place / half, place / half) > 1);
    }
  }
  return inside;
}
//#end
// How much of a pixel at this place the shape covers, and how far the place lies inside of the shape, in pixels, negative outside.
struct Covered {
  share: f32,
  inside: f32,
}
fn covered_at(in: Corner, uv: vec2f) -> Covered {
  var here: Covered;
  //#if CURVES
  if (uses(CURVES)) {
    here.share = filled(in, uv, pixel_size());
    if (plot.hard_edges > 0) { here.share = step(0.5, here.share); }
    here.inside = inside_outline(in, uv, here.share);
  }
  //#else
  if (lacks(CURVES)) {
    here.inside = inside_formula(in, uv);
    here.share = soft_step(max(-plot.strokewidth * scene.px, 0), here.inside);
  }
  //#end
  return here;
}

//#if WRITTEN
fn distance_to_line(p: vec2f, a: vec2f, b: vec2f) -> f32 {
  let d = b - a;
  return distance(p, a + d * clamp(dot(p - a, d) / max(dot(d, d), 1e-8), 0, 1));
}
// How much a letter covers of a pixel while the text is written: a pen draws its outline first, and then it fills. The
// letters follow each other. A text that disappears does the same backwards.
fn written(in: Corner) -> f32 {
  let pixel = pixel_size();
  let time = clamp(1.4 * plot.presence - 0.4 * in.late, 0, 1);
  if (time <= 0) { return 0; }
  let drawn = smoothstep(0, 0.65, time);
  let fills = smoothstep(0.55, 1, time);
  let fill = fills * filled(in, in.uv, pixel);
  if (fills >= 1) { return fill; }
  let all = all_pieces(u32(outline_at(in.piece)));
  let p = in.uv * in.pixels;
  var away = 1e9;
  for (var k = 0u; k < all.count; k++) {
    // Each piece of the outline takes the pen the same time.
    let part = min(drawn * f32(all.count) - f32(k), 1);
    if (part <= 0) { break; }
    let piece = piece_at(all.first + 6 * k);
    var from_point = piece.a;
    for (var step = 1; step <= 4; step++) {
      let s = min(part, f32(step) / 4);
      let to_point = mix(mix(piece.a, piece.c, s), mix(piece.c, piece.b, s), s);
      away = min(away, distance_to_line(p, from_point * in.pixels, to_point * in.pixels));
      from_point = to_point;
      if (s == part) { break; }
    }
  }
  // The line of the pen gets thinner while the letter fills.
  let half_width = 0.5 * (1 - fills) * max(1.2, 0.04 * in.pixels.y);
  let line = clamp(half_width - away + 0.5, 0, 1) * min(1, 4 * (1 - fills));
  return max(fill, line);
}
//#end

// How `uv` changes from one pixel to the next, to the right and down. `fs` finds this before any `if`: inside of one, an M1 Pro gives wrong numbers where the
// two triangles of a marker meet.
var<private> to_right: vec2f;
var<private> to_below: vec2f;
fn pixel_size() -> vec2f { return max(abs(to_right) + abs(to_below), vec2f(1e-6)); }
fn soft_step(edge: f32, far: f32) -> f32 {
  if (plot.hard_edges > 0) { return step(edge, far); }
  return smoothstep(edge - 0.70710678, edge + 0.70710678, far);
}

fn fill_color(in: Corner) -> vec4f {
  var given: vec4f;
  //#if PICTURE
  if (uses(PICTURE)) {
    // A picture is stored column by column.
    let place = mix(region_at(in.piece).xy, region_at(in.piece).zw, clamp(in.uv, vec2f(0), vec2f(1)));
    given = picture_at(place.yx);
  }
  //#else
  if (lacks(PICTURE)) { given = color_at(in.piece); }
  //#end
  return final_color(given);
}

@fragment fn fs(in: Corner) -> Painted {
  var out: Painted;
  //#if ROUND
  let away = (in.at.xy - in.circle.xy) * in.circle.zw;
  if (dot(away, away) >= 1) { discard; }
  //#if EDGES
  out.color = vec4f(in.color.rgb, edges_of_circle(in.at.xy - in.circle.xy, 1 / in.circle.zw));
  //#else
  out.color = vec4f(in.color.rgb, 1);
  //#end
  //#else
  to_right = dpdx(in.uv);
  to_below = dpdy(in.uv);
  //#if COUNTS
  // The square that counts has no color.
  if (in.pixels.x == 0) { return out; }
  //#end
  let fill = fill_color(in);
  // The stroke lies outside the shape, or inside it if its width is negative.
  let stroke = plot.strokewidth * scene.px;

  let here = covered_at(in, in.uv);
  //#if EDGES
  let rises = vec2f(dpdx(here.inside), dpdy(here.inside));
  //#end
  //#if HARD
  if (uses(HARD)) {
    // A marker without a color is a hole inside its stroke.
    let hole = select(1e30, max(-stroke, 0), fill.a <= 0);
    if (here.inside <= -max(stroke, 0) || here.inside >= hole) { discard; }
    var edges = 1.0;
    //#if EDGES
    edges = edges_from_distance(here.inside + max(stroke, 0), rises);
    let half = 0.5 * plot.filled * in.pixels;
    //#if CURVES
    //#else
    if (lacks(CURVES) && plot.shape == 0 && abs(half.x - half.y) < 0.01) {
      // Seen from the center of the circle, the pixel is here, to the right and down.
      let from_center = (in.uv - 0.5) * in.pixels;
      edges = edges_of_circle(vec2f(dot(from_center, to_right * in.pixels), dot(from_center, to_below * in.pixels)), vec2f(half.x + max(stroke, 0)));
    }
    //#end
    //#end
    // The colors of the fill and of the stroke are both known here, so they mix at once.
    let on_stroke = select(0.0, 1 - soft_step(max(-stroke, 0), here.inside), stroke != 0);
    out.color = vec4f(mix(fill.rgb, strokecolor_at(in.piece).rgb, select(on_stroke, 1, fill.a <= 0)), edges);
  }
  //#else
  if (lacks(HARD)) {
    //#if WRITTEN
    var color = vec4f(fill.rgb, fill.a * written(in));
    //#else
    let inside = here.inside;
    var color = vec4f(fill.rgb, fill.a * here.share);
    //#if RIM
    if (stroke != 0) {
      // The stroke covers the edge of the fill.
      color.a = select(0.0, fill.a, inside > -0.7072 || stroke < 0);
      let on_stroke = soft_step(min(-stroke, 0), inside) - soft_step(max(-stroke, 0), inside);
      let line = strokecolor_at(in.piece);
      let behind = select(color, vec4f(line.rgb, 0), inside < -0.5 * stroke);
      color = mix(behind, line, on_stroke);
    }
    if (plot.glowwidth > 0) {
      let far = (abs(inside) - stroke) / (plot.glowwidth * scene.px);
      let glow = vec4f(plot.glowcolor.rgb, plot.glowcolor.a * clamp(1 - far, 0, 1));
      color = mix(glow, color, soft_step(-stroke, inside));
    }
    //#end
    color.a *= presence_at(in.piece);
    //#end
    //#if PAINTED
    //#if RIM
    let shown = color.a;
    //#else
    let shown = color.a / max(fill.a, 1e-6);
    //#end
    color = repaint(color, shown, in.at, vec2f(2 * in.uv.x - 1, 1 - 2 * in.uv.y), in.piece);
    //#end
    //#if COUNTS
    //#else
    if (color.a <= 0.001) { discard; }
    //#end
    //#if NUMBERS
    if (color.a <= FAINT) { discard; }
    out.part = numbered(in.piece);
    //#end
    paint(&out, color, in.at.z);
  }
  //#end
  //#end
  return out;
}
//#end
//#end
