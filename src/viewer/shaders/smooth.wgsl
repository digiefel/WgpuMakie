// Smooth the jagged edges of what has one color for each pixel, and put the frame on the screen.
//
// The alpha of the frame says what the shader does with a pixel:
//
//     alpha * 255   the pixel shows                                  the shader
//     255           the background, or something with hard edges     guesses the edge from the colors
//     254           something that has to stay sharp                 only mixes in what a line or a marker beside it covers
//     1 to 242      an opaque line or marker                         reads where the edges are: see `packed_edges`
//     0             soft edges, mixed while they were drawn          leaves the pixel as it is
//
// To guess an edge, the shader looks for a change of the color. It finds in which direction the edge goes, follows it to both ends, and mixes the pixel
// with its neighbor across the edge, as much as the edge cuts off from the pixel:
//
//     the frame               an edge that goes      the pixels next to a step
//     ░░░░░░░░░░              up by one pixel        get a mix of both colors
//     ░░░░░█████                 ·····▁▂▃▅▇
//     ██████████
//
// This is the idea of Lottes, "FXAA" (2009), without its textures that mix by themselves. With `smaa = true` (`THIRD`), `smaa.wgsl` has found these edges already, and how
// much the pixels beside them mix.
//#if SAMPLES
@group(0) @binding(0) var frame: texture_multisampled_2d<f32>;
//#else
@group(0) @binding(0) var frame: texture_2d<f32>;
//#end
//#if THIRD
// How much each pixel mixes with the one above it, how much that one mixes with it, and the same for the one on its left.
@group(0) @binding(1) var shares: texture_2d<f32>;
//#end

@vertex fn vs(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f {
  return vec4f(f32(i & 1u) * 4 - 1, f32(i >> 1u) * 4 - 1, 0, 1);
}

//#if SAMPLES
// With `msaa = true`, each pixel has four colors, and the screen gets their mean.
@fragment fn fs(@builtin(position) at: vec4f) -> @location(0) vec4f {
  let place = vec2i(at.xy);
  let sum = textureLoad(frame, place, 0) + textureLoad(frame, place, 1) + textureLoad(frame, place, 2) + textureLoad(frame, place, 3);
  return vec4f(0.25 * sum.rgb, 1);
}
//#else
fn at_pixel(place: vec2i) -> vec4f { return textureLoad(frame, clamp(place, vec2i(0), vec2i(textureDimensions(frame)) - 1), 0); }
// The shader compares pixels by red, green or blue alone: the one that differs the most around the pixel. The brightness would hide the edge between a red and a green that are
// equally bright.
var<private> compared: vec3f;
fn light(color: vec4f) -> f32 { return dot(color.rgb, compared); }

fn is_nearer(place: vec2i, own: f32, other: f32) -> bool {
  let here = light(at_pixel(place));
  return abs(here - own) < abs(here - other);
}

// The edges that a line or a marker has saved for its pixel: how far they lie from the pixel's center in the direction of `along_y`, before and after it.
struct Edges { exist: bool, is_flat: bool, before: f32, after: f32 }
fn edges_of(alpha: f32) -> Edges {
  let code = u32(round(alpha * 255));
  if (code == 0 || code > 242) { return Edges(false, false, 2, 2); }
  let is_flat = code <= 121;
  let rest = select(code - 121, code, is_flat);
  var before = 2.0;
  var after = 2.0;
  if (rest <= 81) {
    before = (f32((rest - 1) / 9) + 0.5) / 9;
    after = (f32((rest - 1) % 9) + 0.5) / 9;
  } else if (rest <= 100) {
    before = (f32(rest - 82) + 0.5) / 17;
  } else if (rest <= 119) {
    after = (f32(rest - 101) + 0.5) / 17;
  }
  return Edges(true, is_flat, before, after);
}
// The pixel's own edges say how much of it its neighbors get, and those of its neighbors how much of them reaches into the pixel:
//
//     ┌───┬───┐      The edge of N lies 0.8 pixels above its center, so N reaches 0.3 pixels into P.
//     │ P │   │      With 0.2 pixels, N would be cut off, and P would give it 0.3 of its color.
//     ├───┼───┤
//     │ N │   │
//     └───┴───┘
fn mixed_by_edges(own: vec4f, near: array<vec4f, 4>) -> vec4f {
  var pixels = near;   // above, below, left, right
  let mine = edges_of(own.a);
  var parts = vec4f(0);
  // How far the edges of the neighbors lie beside this pixel, for those whose edges go the other way.
  var beside = array<vec2f, 4>();
  for (var k = 0; k < 4; k++) {
    let is_flat = k < 2;
    let is_before = (k & 1) == 0;
    let other = edges_of(pixels[k].a);
    beside[k] = select(vec2f(2), vec2f(other.before, other.after), other.exist && other.is_flat != is_flat);
    let from_me = select(2.0, select(mine.after, mine.before, is_before), mine.is_flat == is_flat);
    let from_it = select(2.0, select(other.before, other.after, is_before), other.is_flat == is_flat);
    if (from_me < 2) { parts[k] = max(0.5 - from_me, 0); }
    else if (from_it < 2) { parts[k] = clamp(from_it - 0.5, 0, 0.5); }
  }
  if (!mine.exist) {
    // The edges of two neighbors tell the same if one goes across and the other one up.
    parts *= select(vec4f(0, 0, 1, 1), vec4f(1, 1, 0, 0), parts.x + parts.y >= parts.z + parts.w);
    // Where the edge of a circle turns from flat to steep, both look past this pixel. The edge then goes through the two places that they know.
    if (all(parts == vec4f(0))) {
      for (var k = 0; k < 2; k++) {
        for (var j = 0; j < 2; j++) {
          // The neighbor above or below knows how far its edge lies to the left or right, and the one to the side how far up or down.
          let a = beside[k][1 - j];
          let b = beside[2 + j][1 - k];
          if (a >= 2 || b >= 2) { continue; }
          // With both neighbors in the directions 1 and 1, the edge goes from (-a, 1) to (1, -b).
          let normal = normalize(vec2f(1 + b, 1 + a));
          let share = clamp(0.5 + dot(vec2f(a, -1), normal), 0, 0.5);
          parts[k] = 0.5 * share;
          parts[2 + j] = 0.5 * share;
        }
      }
    }
  }
  let weight = parts.x + parts.y + parts.z + parts.w;
  let scale = 1 / max(weight, 1);
  var sum = vec3f(0);
  for (var k = 0; k < 4; k++) { sum += parts[k] * pixels[k].rgb; }
  return vec4f(own.rgb * (1 - weight * scale) + sum * scale, 1);
}

//#if THIRD
fn mixed_by_shares(own: vec4f, place: vec2i) -> vec4f {
  let last = vec2i(textureDimensions(shares)) - 1;
  let here = textureLoad(shares, place, 0);
  let below = select(textureLoad(shares, min(place + vec2i(0, 1), last), 0).y, 0, place.y == last.y);
  let right = select(textureLoad(shares, min(place + vec2i(1, 0), last), 0).w, 0, place.x == last.x);
  // The side with the larger share decides whether the pixel mixes with those above and below it, or with those beside it.
  let is_beside = max(here.z, right) > max(here.x, below);
  let share = select(vec2f(here.x, below), vec2f(here.z, right), is_beside);
  let sum = share.x + share.y;
  if (sum < 0.00001) { return vec4f(own.rgb, 1); }
  let way = select(vec2i(0, 1), vec2i(1, 0), is_beside);
  let mixed = share.x * mix(own.rgb, at_pixel(place - way).rgb, share.x) + share.y * mix(own.rgb, at_pixel(place + way).rgb, share.y);
  return vec4f(mixed / sum, 1);
}
//#end

const FARTHEST = 16;
@fragment fn fs(@builtin(position) at: vec4f) -> @location(0) vec4f {
  let place = vec2i(at.xy);
  let own = at_pixel(place);
  let plain = vec4f(own.rgb, 1);
  if (own.a == 0) { return plain; }
  let n = at_pixel(place + vec2i(0, -1));
  let s = at_pixel(place + vec2i(0, 1));
  let w = at_pixel(place + vec2i(-1, 0));
  let e = at_pixel(place + vec2i(1, 0));
  if (edges_of(own.a).exist || edges_of(n.a).exist || edges_of(s.a).exist || edges_of(w.a).exist || edges_of(e.a).exist) {
    return mixed_by_edges(own, array(n, s, w, e));
  }
  //#if THIRD
  return mixed_by_shares(own, place);
  //#else
  if (min(own.a, min(min(n.a, s.a), min(w.a, e.a))) < 1) { return plain; }
  let far_colors = max(own, max(max(n, s), max(w, e))) - min(own, min(min(n, s), min(w, e)));
  let farthest = max(far_colors.r, max(far_colors.g, far_colors.b));
  compared = select(select(vec3f(0, 0, 1), vec3f(1, 0, 0), far_colors.r == farthest), vec3f(0, 1, 0), far_colors.g == farthest);
  let m = light(own);
  let ln = light(n);
  let ls = light(s);
  let lw = light(w);
  let le = light(e);
  let most = max(m, max(max(ln, ls), max(lw, le)));
  let least = min(m, min(min(ln, ls), min(lw, le)));
  let range = most - least;
  if (range < max(0.03, 0.1 * most)) { return plain; }
  let nw = light(at_pixel(place + vec2i(-1, -1)));
  let ne = light(at_pixel(place + vec2i(1, -1)));
  let sw = light(at_pixel(place + vec2i(-1, 1)));
  let se = light(at_pixel(place + vec2i(1, 1)));
  let across_y = abs(nw + sw - 2 * lw) + 2 * abs(ln + ls - 2 * m) + abs(ne + se - 2 * le);
  let across_x = abs(nw + ne - 2 * ln) + 2 * abs(lw + le - 2 * m) + abs(sw + se - 2 * ls);
  let is_flat = across_y >= across_x;
  let before = select(lw, ln, is_flat);
  let after = select(le, ls, is_flat);
  let side = select(1, -1, abs(before - m) >= abs(after - m));
  let step_across = select(vec2i(side, 0), vec2i(0, side), is_flat);
  let step_along = select(vec2i(0, 1), vec2i(1, 0), is_flat);
  let other = select(after, before, side < 0);
  let middle = 0.5 * (m + other);
  let enough = 0.25 * abs(other - m);
  // Follow the edge both ways, until the mean of the two rows changes.
  var ends = vec2i(FARTHEST);
  var differs = vec2f(0);
  for (var k = 0; k < 2; k++) {
    let way = select(-1, 1, k == 1);
    for (var i = 1; i <= FARTHEST; i++) {
      let next = place + way * i * step_along;
      let mean = 0.5 * (light(at_pixel(next)) + light(at_pixel(next + step_across)));
      differs[k] = mean - middle;
      if (abs(differs[k]) >= enough) { ends[k] = i; break; }
    }
  }
  let is_first = ends.x < ends.y;
  let nearest = f32(select(ends.y, ends.x, is_first)) - 0.5;
  let length = f32(ends.x + ends.y) - 1;
  let difference = select(differs.y, differs.x, is_first);
  // Only the pixels on one side of the edge change.
  var share = 0.0;
  // At a step, the edge goes on in the next row. At a corner, such as that of a bar, it ends, and the corner stays sharp.
  let end = place + select(ends.y, -ends.x, is_first) * step_along;
  let next_row = light(at_pixel(end - step_across));
  let is_step = abs(next_row - m) < abs(next_row - other);
  if (is_step && (m < middle) != (difference < 0) && abs(difference) >= enough) { share = max(0.5 - nearest / length, 0); }
  var mixed = select(select(e, s, is_flat), select(w, n, is_flat), side < 0).rgb;
  // Near 45 degrees, each step is only one or two pixels long, so the steps say little. There, follow the diagonal through the corners of the steps:
  //
  //     ░░░░░█       The edge cuts off a corner of the pixel. The diagonal ends where the edge
  //     ░░░███       leaves it, to the side of the pixel's own color or to the other side, and
  //     ░░████       the corner grows from one end to the other.
  //     ░█████
  let up = select(1, -1, abs(ln - m) >= abs(ls - m));
  let left = select(1, -1, abs(lw - m) >= abs(le - m));
  let beside_y = select(s, n, up < 0);
  let beside_x = select(e, w, left < 0);
  let far = 0.5 * (light(beside_y) + light(beside_x));
  let near = 0.5 * abs(far - m);
  let is_corner = abs(light(beside_y) - far) < 0.5 * near && abs(select(ln, ls, up < 0) - m) < near && abs(select(lw, le, left < 0) - m) < near;
  if (is_corner) {
    var steps = vec2i(0);
    // Where the diagonal ends: -1 at the other color, 1 at the pixel's own, 0 if it is longer than `FARTHEST`.
    var turns = vec2i(0);
    for (var k = 0; k < 2; k++) {
      let way = select(-1, 1, k == 1);
      for (var i = 1; i <= FARTHEST; i++) {
        let next = place + way * i * vec2i(left, -up);
        if (!is_nearer(next, m, far)) { turns[k] = -1; break; }
        if (is_nearer(next + vec2i(0, up), m, far) || is_nearer(next + vec2i(left, 0), m, far)) { turns[k] = 1; break; }
        steps[k] = i;
      }
    }
    let count = f32(steps.x + steps.y) + 1;
    if (count > 1 && count >= length) {
      let along = select((f32(select(steps.y, steps.x, turns.x < turns.y)) + 0.5) / count, 0.5, turns.x == turns.y);
      share = 0.5 * (1 - along) * (1 - along);
      mixed = 0.5 * (beside_y.rgb + beside_x.rgb);
    }
  }
  // A single pixel that differs from all around it mixes with them.
  let around = (2 * (ln + ls + lw + le) + nw + ne + sw + se) / 12;
  share = max(share, 0.5 * smoothstep(0.6, 1, abs(around - m) / range));
  return vec4f(mix(own.rgb, mixed, share), 1);
  //#end
}
//#end
