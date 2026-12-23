// A marker or a letter is a rectangle at a point. The shader for the pixels computes what its shape covers: from a
// formula, as for a circle, or from the curves of its outline.
//
// A place in the rectangle is `uv`, from (0, 0) at its top left to (1, 1) at its bottom right.

struct Corner {
  @builtin(position) @invariant at: vec4f,
  @location(0) uv: vec2f,
  @location(1) @interpolate(flat) piece: u32,
  // The size of the rectangle in pixels.
  @location(2) @interpolate(flat) pixels: vec2f,
}

fn turn(q: vec4f, v: vec3f) -> vec3f { return v + 2 * cross(q.xyz, cross(q.xyz, v) + q.w * v); }
// From the directions of the marker to those of its space.
fn turned(q: vec4f, v: vec3f) -> vec3f {
  let own = select(v, (plot.model * vec4f(v, 0)).xyz, plot.transform_marker > 0);
  return turn(q, own);
}

@vertex fn vs(@builtin(vertex_index) corner: u32, @builtin(instance_index) i: u32) -> Corner {
  var out: Corner;
  out.at = NOWHERE;
  out.piece = i;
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
  let q = rotation_at(i);
  let right = markerspace * vec4f(turned(q, vec3f(1, 0, 0)), 0);
  let up = markerspace * vec4f(turned(q, vec3f(0, 1, 0)), 0);
  let middle = plot.scale.xy * (offset_at(i) + 0.5 * size_at(i));
  let center = base + right * middle.x + up * middle.y;

  // How many pixels a step of 1 to the right and up is, near the center.
  let right_px = 0.5 * scene.size * (right.xy - center.xy / center.w * right.w) / center.w;
  let up_px = 0.5 * scene.size * (up.xy - center.xy / center.w * up.w) / center.w;
  out.pixels = abs(size) * max(vec2f(length(right_px), length(up_px)), vec2f(1e-6));
  // The room around the shape for its soft edge, its stroke and its glow.
  let room = 1 + scene.px * (max(plot.strokewidth, 0) + plot.glowwidth);
  let side = vec2f(f32(corner >> 1), f32(1 - (corner & 1)));
  let local = (side - 0.5) * (1 + 2 * room / out.pixels);
  out.uv = 0.5 + vec2f(local.x, -local.y);
  out.at = center + right * local.x * size.x + up * local.y * size.y;
  out.at.z = picture_depth(out.at.z, out.at.w, plot.depth_shift);
  return out;
}

//#if CURVES
// The outline of a letter or marker is a list of parabolas, each with a start, a control point and an end. Each goes only
// up or only down. `outlines` holds all outlines of the figure one after the other, and `outline_at(i)` is where that of
// marker `i` begins:
//
//     ┌─────────┬─────────┬──────────────────────────┬─────────────────────┬────────────────────┐
//     │ pieces  │ bands   │ for each band: its first │ all pieces, 6 values│ the pieces of band │
//     │         │         │ value and its pieces     │ for each            │ 1, of band 2, …    │
//     └─────────┴─────────┴──────────────────────────┴─────────────────────┴────────────────────┘
//
// A *band* is a horizontal strip of the rectangle. A pixel reads only the pieces of the band that it lies in, so that a
// large letter with many curves stays fast. A band also has the pieces that lie up to half its height beyond it, which
// covers the whole pixel, if that is not higher than the band.
struct Pieces { first: u32, count: u32 }
fn pieces_near(outline: u32, y: f32, height: f32) -> Pieces {
  let bands = outlines_at(outline + 1);
  if (bands * height > 1) { return all_pieces(outline); }
  let band = u32(clamp(y * bands, 0, bands - 1));
  let at = outline + 2 + 2 * band;
  return Pieces(outline + u32(outlines_at(at)), u32(outlines_at(at + 1)));
}
fn all_pieces(outline: u32) -> Pieces {
  return Pieces(outline + 2 + 2 * u32(outlines_at(outline + 1)), u32(outlines_at(outline)));
}
struct Piece { a: vec2f, c: vec2f, b: vec2f }
fn piece_at(i: u32) -> Piece {
  return Piece(
    vec2f(outlines_at(i), outlines_at(i + 1)),
    vec2f(outlines_at(i + 2), outlines_at(i + 3)),
    vec2f(outlines_at(i + 4), outlines_at(i + 5)),
  );
}

// Where a piece reaches the height `y`.
fn x_at(a: vec2f, c: vec2f, b: vec2f, y: f32) -> f32 {
  let k = a.y - 2 * c.y + b.y;
  let h = c.y - a.y;
  let root = sqrt(max(h * h - k * (a.y - y), 0));
  let q = h + select(-root, root, b.y > a.y);
  let t = select(clamp((y - a.y) / q, 0, 1), 0, q == 0);
  return mix(mix(a.x, c.x, t), mix(c.x, b.x, t), t);
}
// The integral of clamp(x, 0, 1).
fn area(x: f32) -> f32 {
  let c = clamp(x, 0, 1);
  return 0.5 * c * c + max(x - 1, 0);
}
// The share of a rectangle that the outline encloses. `low` is the corner of the rectangle with the smallest `uv`.
fn covered_share(outline: u32, low: vec2f, size: vec2f) -> f32 {
  let near = pieces_near(outline, low.y + 0.5 * size.y, size.y);
  var sum = 0.0;
  for (var k = 0u; k < near.count; k++) {
    let p = piece_at(near.first + 6 * k);
    let a = (p.a - low) / size;
    let c = (p.c - low) / size;
    let b = (p.b - low) / size;
    let start = clamp(a.y, 0, 1);
    let stop = clamp(b.y, 0, 1);
    if (start == stop || min(min(a.x, b.x), c.x) >= 1) { continue; }
    let left = 1 - x_at(a, c, b, start);
    let right = 1 - x_at(a, c, b, stop);
    let d = right - left;
    sum += (stop - start) * select((area(right) - area(left)) / d, clamp(0.5 * (left + right), 0, 1), abs(d) < 1e-3);
  }
  return min(abs(sum), 1);
}

//#if RIM
// The distance from `p` to a parabola: to the nearest of the places where the line to `p` is at a right angle to it. Those
// are the roots of a cubic equation. See https://iquilezles.org/articles/distfunctions2d.
fn distance_to_piece(p: vec2f, a: vec2f, c: vec2f, b: vec2f) -> f32 {
  let e = c - a;
  let f = a - 2 * c + b;
  let d = a - p;
  let ff = dot(f, f);
  let chord = b - a;
  if (ff < 1e-5 * dot(chord, chord)) {
    return length(d + chord * clamp(-dot(d, chord) / max(dot(chord, chord), 1e-12), 0, 1));
  }
  let kx = dot(e, f) / ff;
  let ky = (2 * dot(e, e) + dot(d, f)) / (3 * ff);
  let kz = dot(d, e) / ff;
  let u = ky - kx * kx;
  let v = kx * (2 * kx * kx - 3 * ky) + kz;
  let h = v * v + 4 * u * u * u;
  if (h >= 0) {
    let s = sqrt(h);
    let x = 0.5 * (vec2f(s, -s) - v);
    let roots = sign(x) * pow(abs(x), vec2f(1.0 / 3.0));
    let t = clamp(roots.x + roots.y - kx, 0, 1);
    return length(d + (2 * e + f * t) * t);
  }
  let z = sqrt(-u);
  let w = acos(clamp(v / (2 * u * z), -1, 1)) / 3;
  let m = cos(w);
  let n = sin(w) * 1.7320508;
  let t = clamp(vec2f(m + m, -n - m) * z - kx, vec2f(0), vec2f(1));
  return min(length(d + (2 * e + f * t.x) * t.x), length(d + (2 * e + f * t.y) * t.y));
}
fn distance_to_outline(outline: u32, uv: vec2f, pixels: vec2f) -> f32 {
  let all = all_pieces(outline);
  var nearest = 1e30;
  for (var k = 0u; k < all.count; k++) {
    let p = piece_at(all.first + 6 * k);
    nearest = min(nearest, distance_to_piece(uv * pixels, p.a * pixels, p.c * pixels, p.b * pixels));
  }
  return nearest;
}
//#end

fn filled(in: Corner, uv: vec2f, pixel: vec2f) -> f32 {
  return covered_share(u32(outline_at(in.piece)), uv - 0.5 * pixel, pixel);
}
// How far a place lies inside of the shape, in pixels, negative outside.
fn inside_shape(in: Corner, uv: vec2f) -> f32 {
  let pixel = pixel_of(in);
  let share = filled(in, uv, pixel);
  //#if RIM
  let far = distance_to_outline(u32(outline_at(in.piece)), uv, in.pixels);
  return select(-far, far, share > 0.5);
  //#else
  return share - 0.5;
  //#end
}
//#else
// How far a place lies inside of the shape, in pixels, negative outside.
fn inside_shape(in: Corner, uv: vec2f) -> f32 {
  let half = 0.5 * plot.filled * in.pixels;
  let p = (uv - 0.5) * in.pixels;
  switch u32(plot.shape) {
    case 1 {
      let d = abs(p) - half;
      return -(length(max(d, vec2f(0))) + min(max(d.x, d.y), 0));
    }
    // A rectangle with round corners, of 0.2 of its size.
    case 2 {
      let radius = 0.4 * min(half.x, half.y);
      let d = abs(p) - half + radius;
      return radius - length(max(d, vec2f(0))) - min(max(d.x, d.y), 0);
    }
    case 4 {
      let size = 2 * min(half.x, half.y);
      let q = p / size;
      let sides = 1.4142135 * vec2f(q.x - q.y, q.x + q.y);
      return -max(max(abs(sides.x), abs(sides.y)) - 0.35355338, q.y) * size;
    }
    // A circle, or an ellipse if the marker is wider than high. The nearest point of an ellipse is found by Newton's
    // method. See https://iquilezles.org/articles/ellipsedist.
    default {
      if (abs(half.x - half.y) < 0.01) { return half.x - length(p); }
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
      return select(far, -far, dot(place / half, place / half) > 1);
    }
  }
}
//#end

fn pixel_of(in: Corner) -> vec2f { return max(fwidth(in.uv), vec2f(1e-6)); }
fn soft_step(edge: f32, far: f32) -> f32 { return smoothstep(edge - 0.70710678, edge + 0.70710678, far); }

fn fill_color(in: Corner) -> vec4f {
  //#if PICTURE
  // A picture is stored column by column.
  let place = mix(region_at(in.piece).xy, region_at(in.piece).zw, clamp(in.uv, vec2f(0), vec2f(1)));
  return final_color(picture_at(place.yx));
  //#else
  return final_color(color_at(in.piece));
  //#end
}

@fragment fn fs(in: Corner) -> Painted {
  var out: Painted;
  let fill = fill_color(in);
  // The stroke lies outside the shape, or inside it if its width is negative.
  let stroke = plot.strokewidth * scene.px;

  //#if HARD
  let right = dpdx(in.uv);
  let down = dpdy(in.uv);
  let x = in.uv.x + right.x * SAMPLES_X + down.x * SAMPLES_Y;
  let y = in.uv.y + right.y * SAMPLES_X + down.y * SAMPLES_Y;
  let inside = vec4f(
    inside_shape(in, vec2f(x.x, y.x)),
    inside_shape(in, vec2f(x.y, y.y)),
    inside_shape(in, vec2f(x.z, y.z)),
    inside_shape(in, vec2f(x.w, y.w)),
  );
  // A marker without a color is a hole inside its stroke.
  let hole = select(1e30, max(-stroke, 0), fill.a <= 0);
  let covers = (inside > vec4f(-max(stroke, 0))) & (inside < vec4f(hole));
  out.samples = mask(covers);
  if (out.samples == 0) { discard; }
  let covered = select(vec4f(0), vec4f(1), covers);
  let on_stroke = select(vec4f(0), covered, inside < vec4f(max(-stroke, 0)));
  out.color = vec4f(mix(fill.rgb, strokecolor_at(in.piece).rgb, dot(on_stroke, vec4f(1)) / dot(covered, vec4f(1))), 1);
  //#else

  let inside = inside_shape(in, in.uv);
  //#if CURVES
  let share = filled(in, in.uv, pixel_of(in));
  //#else
  let share = soft_step(max(-stroke, 0), inside);
  //#end
  var color = vec4f(fill.rgb, fill.a * share);
  //#if RIM
  if (stroke != 0) {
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
  if (color.a <= 0.001) { discard; }
  out.color = covering(color);
  //#end
  return out;
}
