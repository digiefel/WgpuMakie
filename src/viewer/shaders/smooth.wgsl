// Smooth the jagged edges of what has one color for each pixel, and put the frame on the screen.
//
// The alpha of the frame starts at 1, and a plot with soft edges, such as a line or a text, lowers it by its own opacity. The shader leaves alone what such
// a plot can have changed, and looks for edges in the rest. It finds in which
// direction the edge goes, follows it to both ends, and mixes the pixel with its neighbor across the edge, as much as the edge cuts off from the pixel:
//
//     the frame               an edge that goes      the pixels next to a step
//     ░░░░░░░░░░              up by one pixel        get a mix of both colors
//     ░░░░░█████                 ·····▁▂▃▅▇
//     ██████████
//
// This is the idea of Lottes, "FXAA" (2009), without its textures that mix by themselves.
@group(0) @binding(0) var frame: texture_2d<f32>;

@vertex fn vs(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f {
  return vec4f(f32(i & 1u) * 4 - 1, f32(i >> 1u) * 4 - 1, 0, 1);
}

fn at_pixel(place: vec2i) -> vec4f { return textureLoad(frame, clamp(place, vec2i(0), vec2i(textureDimensions(frame)) - 1), 0); }
// Red and blue count half as much as green, which looks the brightest. To the eye, blue is darker than that, but its edges have to be found too.
fn light(color: vec4f) -> f32 { return dot(color.rgb, vec3f(0.25, 0.5, 0.25)); }

const FARTHEST = 16;
@fragment fn fs(@builtin(position) at: vec4f) -> @location(0) vec4f {
  let place = vec2i(at.xy);
  let own = at_pixel(place);
  let n = at_pixel(place + vec2i(0, -1));
  let s = at_pixel(place + vec2i(0, 1));
  let w = at_pixel(place + vec2i(-1, 0));
  let e = at_pixel(place + vec2i(1, 0));
  let plain = vec4f(own.rgb, 1);
  let m = light(own);
  let ln = light(n);
  let ls = light(s);
  let lw = light(w);
  let le = light(e);
  let most = max(m, max(max(ln, ls), max(lw, le)));
  let least = min(m, min(min(ln, ls), min(lw, le)));
  let range = most - least;
  // A line with the opacity 0.1 changes a pixel by at most 0.1. A larger difference is the edge of something else.
  let by_soft = 1 - min(own.a, min(min(n.a, s.a), min(w.a, e.a)));
  if (range < max(0.03, 0.1 * most) + by_soft) { return plain; }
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
  // A single pixel that differs from all around it mixes with them.
  let around = (2 * (ln + ls + lw + le) + nw + ne + sw + se) / 12;
  share = max(share, 0.5 * smoothstep(0.6, 1, abs(around - m) / range));
  let neighbor = select(select(e, s, is_flat), select(w, n, is_flat), side < 0);
  return vec4f(mix(own.rgb, neighbor.rgb, share), 1);
}
