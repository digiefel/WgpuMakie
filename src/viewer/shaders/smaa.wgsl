// Find the jagged edges in the finished frame, and how much the pixels beside them mix, for `smaa = true`. `smooth.wgsl` then mixes them:
//
//     FIRST: find the edges       SECOND: draw a straight line through the steps,      `smooth.wgsl`: mix both pixels
//                                 and measure what it cuts off from each pixel         at the edge
//     ░░░░░░░░░░                  ░░░░░░░░░░                                           ░░░░░░░░░░
//     ░░░░░┏━━━━                  ·····▁▂▃▅▇   from the middle of one step             ░░░░▒▓████
//     ━━━━━┛████                  ▁▂▃▅▇█████   to the middle of the next               ░▒▓███████
//
// This is the version for one sample in each pixel of Jimenez and others, "SMAA: Enhanced Subpixel Morphological Antialiasing" (2012). The original reads
// the areas under the lines from a texture of 180 kB. They follow from the lines, so `areas_beside` and `areas_beside_diagonal` compute them.
//
// It follows the original code, whose license is:
//
//     Copyright (C) 2013 Jorge Jimenez (jorge@iryoku.com)
//     Copyright (C) 2013 Jose I. Echevarria (joseignacioechevarria@gmail.com)
//     Copyright (C) 2013 Belen Masia (bmasia@unizar.es)
//     Copyright (C) 2013 Fernando Navarro (fernandn@microsoft.com)
//     Copyright (C) 2013 Diego Gutierrez (diegog@unizar.es)
//
//     Permission is hereby granted, free of charge, to any person obtaining a copy
//     this software and associated documentation files (the "Software"), to deal in
//     the Software without restriction, including without limitation the rights to
//     use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of
//     the Software, and to permit persons to whom the Software is furnished to do so,
//     subject to the following conditions:
//
//     The above copyright notice and this permission notice shall be included in all
//     copies or substantial portions of the Software. As clarification, there is no
//     requirement that the copyright notice and permission be included in binary
//     distributions of the Software.
//
//     THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
//     IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS
//     FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR
//     COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER
//     IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN
//     CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

//#if SECOND
@group(0) @binding(0) var edges: texture_2d<f32>;
//#else
@group(0) @binding(0) var frame: texture_2d<f32>;
//#end

@vertex fn vs(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f {
  return vec4f(f32(i & 1u) * 4 - 1, f32(i >> 1u) * 4 - 1, 0, 1);
}

// An edge has a bit in the pixel to its right, or in the one below it.
const LEFT = 1u;
const TOP = 2u;

//#if FIRST
fn at_pixel(place: vec2i) -> vec4f { return textureLoad(frame, clamp(place, vec2i(0), vec2i(textureDimensions(frame)) - 1), 0); }
// How much two pixels differ in the color that differs the most. Only pixels with the alpha 1 have an edge here: see the table in `smooth.wgsl`.
fn contrast(a: vec4f, b: vec4f) -> f32 {
  let far = abs(a.rgb - b.rgb);
  return select(max(far.r, max(far.g, far.b)), 0, min(a.a, b.a) < 1);
}
const LEAST = 0.05;
@fragment fn fs(@builtin(position) at: vec4f) -> @location(0) vec4f {
  let place = vec2i(at.xy);
  let own = at_pixel(place);
  let left = at_pixel(place + vec2i(-1, 0));
  let top = at_pixel(place + vec2i(0, -1));
  let here = vec2f(contrast(own, left), contrast(own, top));
  if (all(here < vec2f(LEAST))) { return vec4f(0); }
  // Beside an edge that is more than twice as strong, a weak one shows little.
  let beside = max(vec2f(contrast(own, at_pixel(place + vec2i(1, 0))), contrast(own, at_pixel(place + vec2i(0, 1)))),
    vec2f(contrast(left, at_pixel(place + vec2i(-2, 0))), contrast(top, at_pixel(place + vec2i(0, -2)))));
  let most = max(max(here.x, here.y), max(beside.x, beside.y));
  let is_edge = (here >= vec2f(LEAST)) & (2 * here >= vec2f(most));
  return vec4f(f32(select(0u, LEFT, is_edge.x) | select(0u, TOP, is_edge.y)) / 255);
}
//#end

//#if SECOND
fn edges_at(place: vec2i) -> u32 { return u32(255 * textureLoad(edges, clamp(place, vec2i(0), vec2i(textureDimensions(edges)) - 1), 0).r + 0.5); }
fn has(place: vec2i, edge: u32) -> f32 { return f32((edges_at(place) & edge) != 0); }

const FARTHEST = 32;
const FARTHEST_DIAGONAL = 16;
// The areas on both sides of an edge that a line cuts off from the two pixels beside it, in the pixel `before.x` pixels after the start of the edge and `before.y` before its
// end. The line starts at the height `ends.x`, crosses the edge in its middle and ends at the height `ends.y`:
//
//      0.5 ┃▔▔▔▔▄▄▄▄▁▁▁▁                             x: what lies below 0
//        0 ┠┄┄┄┄┼┄┄┄┄┼┄┄┄┄┼┄┄┄┄┨                      y: what lies above 0
//     -0.5                ▔▔▔▔▀▀▀▀▁▁▁▁┃
fn areas_beside(before: vec2f, ends: vec2f) -> vec2f {
  let length = before.x + before.y + 1;
  let inside = clamp(0.5 * length - before, vec2f(0), vec2f(1));
  var areas = abs(ends) * inside * (1 - (2 * before + inside) / length);
  // Where the edge bends back at both ends, a short one would hardly show.
  if (ends.x * ends.y > 0) { areas = mix(sqrt(0.5 * areas), areas, min(length / 32, 1)); }
  return vec2f(dot(areas, vec2f(ends < vec2f(0))), dot(areas, vec2f(ends > vec2f(0))));
}

// Whether the edge `crossing` is at `place`, and no edge turns away from it at `turn`.
fn goes_straight(place: vec2i, turn: vec2i, edge: u32, crossing: u32) -> f32 { return f32((edges_at(place) & crossing) != 0 && (edges_at(turn) & edge) == 0); }

// Follow the edge at the side `edge` of the pixel both ways, along `way`, until another edge crosses it or it ends. `across` goes to the pixel on its other side.
fn shares_beside(place: vec2i, edge: u32, way: vec2i) -> vec2f {
  let across = -way.yx;
  let crossing = LEFT + TOP - edge;
  var steps = vec2i(FARTHEST);
  for (var i = 0; i < FARTHEST; i++) {
    let here = edges_at(place - i * way);
    if (((here | edges_at(place - i * way + across)) & crossing) != 0 || (edges_at(place - (i + 1) * way) & edge) == 0) { steps.x = i; break; }
  }
  for (var i = 0; i < FARTHEST; i++) {
    let next = edges_at(place + (i + 1) * way);
    if (((next | edges_at(place + (i + 1) * way + across)) & crossing) != 0 || (next & edge) == 0) { steps.y = i; break; }
  }
  let start = place - steps.x * way;
  let end = place + (steps.y + 1) * way;
  // An edge that crosses goes to one side, and the line starts in the middle of it. If it goes to both, the other end decides.
  let own = vec2f(has(start, crossing), has(end, crossing));
  let other = vec2f(has(start + across, crossing), has(end + across, crossing));
  var ends = 0.5 * (other - own);
  let goes_through = own * other > vec2f(0);
  if (goes_through.x && !goes_through.y) { ends.x = -ends.y; }
  if (goes_through.y && !goes_through.x) { ends.y = -ends.x; }
  // At the corner of a bar, the edge that crosses goes on straight for another pixel, and the corner stays sharp. In a line that is one pixel wide, the edge of its other side
  // can be there. That one is no corner, because the edge turns before it.
  // A side of a few pixels is more often that of a small marker, which looks better round.
  let is_nearest = vec2f(steps <= steps.yx);
  let sharp = min(f32(steps.x + steps.y + 1) / 8, 1) * is_nearest / (is_nearest.x + is_nearest.y);
  let own_corners = vec2f(goes_straight(start - across, start - across, edge, crossing), goes_straight(end - across, end - across - way, edge, crossing));
  let other_corners = vec2f(goes_straight(start + 2 * across, start + across, edge, crossing), goes_straight(end + 2 * across, end + across - way, edge, crossing));
  return areas_beside(vec2f(steps), ends) * (1 - vec2f(dot(sharp, own_corners), dot(sharp, other_corners)));
}

// The integral of `clamp(x, 0, 1)` from 0 on.
fn below(x: vec2f) -> vec2f { return select(0.5 * max(x, vec2f(0)) * max(x, vec2f(0)), x - 0.5, x > vec2f(1)); }
// The areas that a line from `start` to `end` cuts off from the pixel at (`at` + 1, `at`) and from the one above it. The line goes up to the right.
fn areas_under(start: vec2f, end: vec2f, at: f32) -> vec2f {
  let slope = (end.y - start.y) / (end.x - start.x);
  let heights = start.y + slope * (at + vec2f(1, 2) - start.x) - at;
  let own = below(heights);
  let next = below(heights - 1);
  return vec2f(1 - (own.y - own.x) / slope, (next.y - next.x) / slope);
}
// The same for a diagonal, whose ends are 0 if nothing crosses it there, 1 or 2 if an edge goes on up or to the side, and 3 for both. For most ends, two lines are possible, and
// the areas are their mean.
fn areas_beside_diagonal(before: vec2f, ends: vec2u) -> vec2f {
  let length = before.x + before.y + 1;
  let is_open = ends == vec2u(0);
  let start = select(select(vec2f(1), vec2f(1, 0), ends.x == 1), select(vec2f(0), vec2f(1), is_open.y), is_open.x);
  let end = select(select(vec2f(1), vec2f(1, 0), ends.y == 2), select(vec2f(0), vec2f(1), is_open.x), is_open.y);
  let other_start = vec2f(1, f32(ends.x == 2));
  let other_end = vec2f(1, f32(ends.y == 1));
  return 0.5 * (areas_under(start, end + length, before.x) + areas_under(other_start, other_end + length, before.x));
}

// Where the steps are one pixel long, follow their corners. `way` goes up along the diagonal: to the right for one that rises, to the left for one that falls.
fn shares_beside_diagonal(place: vec2i, way: vec2i) -> vec2f {
  // The vertical edges of a falling diagonal are on the right of its pixels.
  let shift = vec2i(select(0, 1, way.x < 0), 0);
  var steps = vec2i(0);
  var goes_on = vec2<bool>(false);
  for (var k = 0; k < 2; k++) {
    let on = select(way, -way, (k == 0) == (way.x > 0));
    // The lower half of a step needs its vertical edge.
    if (on.y > 0 && has(place + shift, LEFT) == 0) { continue; }
    var count = 0;
    loop {
      let next = place + (count + 1) * on;
      let is_flat = has(next, TOP) != 0;
      let is_steep = has(next + shift, LEFT) != 0;
      if (!is_flat || !is_steep) {
        if (on.y > 0 && is_flat) { count++; }
        break;
      }
      count++;
      if (count == FARTHEST_DIAGONAL - 1) { goes_on[k] = true; break; }
    }
    steps[k] = count;
  }
  if (steps.x + steps.y <= 2) { return vec2f(0); }
  let to_right = vec2i(1, select(1, -1, way.x > 0));
  let start = place - steps.x * to_right;
  let end = place + steps.y * to_right + vec2i(1, 0);
  let rises = way.x > 0;
  var ends = vec2u(2 * vec2f(has(start - vec2i(1, 0), TOP), has(end, TOP)) + vec2f(has(start - vec2i(0, select(1, 0, rises)), LEFT), has(end - vec2i(0, select(0, 1, rises)), LEFT)));
  ends = select(ends, vec2u(0), goes_on);
  let areas = areas_beside_diagonal(vec2f(steps), ends);
  return select(areas.yx, areas, rises);
}

// What each pixel gets from the one above it and gives to it, and the same for the one on its left.
@fragment fn fs(@builtin(position) at: vec4f) -> @location(0) vec4f {
  let place = vec2i(at.xy);
  let own = edges_at(place);
  if (own == 0) { return vec4f(0); }
  var both = vec4f(0);
  if ((own & TOP) != 0) {
    let diagonal = shares_beside_diagonal(place, vec2i(1, -1)) + shares_beside_diagonal(place, vec2i(-1, -1));
    if (any(diagonal != vec2f(0))) { return vec4f(diagonal, 0, 0); }
    both = vec4f(shares_beside(place, TOP, vec2i(1, 0)), 0, 0);
  }
  if ((own & LEFT) != 0) { both = vec4f(both.xy, shares_beside(place, LEFT, vec2i(0, 1))); }
  return both;
}
//#end
