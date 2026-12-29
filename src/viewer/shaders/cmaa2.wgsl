// CMAA2, a smoothing of the finished frame: Strugar and Pesce, "Conservative Morphological Anti-Aliasing 2.0" (Intel, 2018). It looks for one shape only, a step of one
// pixel in an edge, and starts from there:
//
//     FIRST: find the edges       SECOND: at each step, measure how far it is      THIRD: mix, and soften corners that belong to no
//                                 from there to the next ones, and tell the        long edge a little
//                                 pixels along the edge how much to mix
//     ░░░░░░░░░░                  ░░░░░░░░░░                                       ░░░░░░░░░░
//     ░░░░░┏━━━━                  ░░◀──┏━━──▶                                      ░░░░▒▓████
//     ━━━━━┛████                  ◀──━━┛██──▶                                      ░▒▓███████
//
// The original keeps lists of the pixels to mix, whose length has a limit. Here each pixel has one number in which SECOND adds up what the steps around it say.
@group(0) @binding(0) var frame: texture_2d<f32>;
//#if FIRST
//#else
@group(0) @binding(1) var edges: texture_2d<f32>;
//#end
//#if SECOND
@group(0) @binding(2) var<storage, read_write> shares: array<atomic<u32>>;
//#end
//#if THIRD
@group(0) @binding(2) var<storage, read> shares: array<u32>;
//#end

//#if SECOND
//#else
@vertex fn vs(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f {
  return vec4f(f32(i & 1u) * 4 - 1, f32(i >> 1u) * 4 - 1, 0, 1);
}
//#end

// An edge has a bit in both pixels beside it. In a vector, the edges come in the same order: right, below, left, above.
const RIGHT = 1u;
const BELOW = 2u;
const LEFT = 4u;
const ABOVE = 8u;

// The number of a pixel has 7 bits for each neighbor that it mixes with, in this order, for the sum of its shares, and then how many steps gave one.
const SHARE_BITS = 7u;
const STEPS_BIT = 28u;
const MOST_STEPS = 3u;
// A share is at most 0.56, so that three of them fit.
const SHARE_UNITS = 75.0;

//#if FIRST
fn at_pixel(place: vec2i) -> vec4f { return textureLoad(frame, clamp(place, vec2i(0), vec2i(textureDimensions(frame)) - 1), 0); }
// How much two pixels differ. What a plot with soft edges can have changed doesn't count: the alpha of the frame starts at 1, and such a plot lowers it by its own opacity.
fn contrast(a: vec4f, b: vec4f) -> f32 { return max(dot(abs(a.rgb - b.rgb), vec3f(0.299, 0.587, 0.114)) - (1 - min(a.a, b.a)), 0); }
const LEAST = 0.05;
@fragment fn fs(@builtin(position) at: vec4f) -> @location(0) vec4f {
  let place = vec2i(at.xy);
  let own = at_pixel(place);
  let n = at_pixel(place + vec2i(0, -1));
  let s = at_pixel(place + vec2i(0, 1));
  let w = at_pixel(place + vec2i(-1, 0));
  let e = at_pixel(place + vec2i(1, 0));
  let here = vec4f(contrast(own, e), contrast(own, s), contrast(own, w), contrast(own, n));
  if (all(here <= vec4f(LEAST))) { return vec4f(0); }
  let nw = at_pixel(place + vec2i(-1, -1));
  let ne = at_pixel(place + vec2i(1, -1));
  let sw = at_pixel(place + vec2i(-1, 1));
  let se = at_pixel(place + vec2i(1, 1));
  // Strong edges that meet the ends of an edge make it count less.
  let meets = vec4f(max(contrast(e, se), contrast(e, ne)), max(contrast(s, se), contrast(s, sw)), max(contrast(w, sw), contrast(w, nw)), max(contrast(n, ne), contrast(n, nw)));
  let is_edge = here - 0.1 * max(meets, max(here.yxyx, here.wzwz)) > vec4f(LEAST);
  return vec4f(dot(vec4f(is_edge), vec4f(1, 2, 4, 8)) / 255);
}
//#else
fn edges_at(place: vec2i) -> u32 {
  if (any(place < vec2i(0)) || any(place >= vec2i(textureDimensions(edges)))) { return 0; }
  return u32(255 * textureLoad(edges, place, 0).r + 0.5);
}
fn each_edge(here: u32) -> vec4f { return vec4f((vec4u(here) & vec4u(RIGHT, BELOW, LEFT, ABOVE)) != vec4u(0)); }
fn number_of(place: vec2i) -> u32 { return u32(place.y) * textureDimensions(edges).x + u32(place.x); }
//#end

//#if SECOND
// How surely there is a step on the right side of the pixel, up to 4, for both kinds of steps. The edges are those of the pixel, of the one before it, and of the two after it.
//
//       ┏━━        ━━┓
//     ━━┛            ┗━━
//      x: up      y: down
fn score_steps(own: vec4f, before: vec4f, next: vec4f, second: vec4f) -> vec2f {
  let up = own.x * own.y * next.w * (2 + before.y + second.w - own.w - next.y - 0.7 * (second.y + before.w + own.z + next.x));
  let down = own.x * own.w * next.y * (2 + before.w + second.y - own.y - next.w - 0.7 * (second.w + before.y + own.z + next.x));
  return vec2f(up, down);
}

const FARTHEST = 86.0;
// Follow the edge from the step both ways, and give its pixels their shares.
fn follow_step(place: vec2i, is_flat: bool, is_up: bool, missing: f32) {
  let way = select(vec2i(0, -1), vec2i(1, 0), is_flat);
  let sides = select(vec2u(LEFT, RIGHT), vec2u(ABOVE, BELOW), is_flat);
  // The pixels before the step have the edge on one side, and those after it on the other one.
  let edge = select(sides, sides.yx, is_up);
  var lengths = vec2f(1);
  var goes_on = vec2<bool>(true);
  loop {
    let here = vec2u(edges_at(place - i32(lengths.x) * way), edges_at(place + (i32(lengths.y) + 1) * way));
    goes_on = goes_on & ((here & edge) != vec2u(0));
    lengths += vec2f(goes_on);
    // One side that is much longer than the other says no more about the slope.
    if (!any(goes_on) || max(lengths.x, lengths.y) >= min(FARTHEST, 1.25 * min(lengths.x, lengths.y) - 0.25)) { break; }
  }
  lengths -= missing;
  let both = lengths.x + lengths.y;
  if (both < 5) { return; }
  // The mix goes from 0 in the middle of one side to 1 in the middle of the other. The numbers were found by trying.
  let odd = 0.22 * (lengths % vec2f(2));
  let first = 1 - floor(0.5 * (lengths.x + 1));
  let last = floor(0.5 * (lengths.y + 1));
  let rate = 1 / (last - first + 1 - odd.x - odd.y);
  let strength = min(0.15 * (both - missing), 1);
  // The direction in which the pixels before the step mix, as a place among right, below, left and above. Those after the step mix with the opposite one.
  let toward = select(select(2u, 0u, is_up), select(3u, 1u, is_up), is_flat);
  for (var i = first; i <= last; i += 1) {
    let one = place + i32(i) * way;
    if (any(one < vec2i(0)) || any(one >= vec2i(textureDimensions(edges)))) { continue; }
    let along = (i + 0.5 - odd.x - first) * rate;
    let is_after = i > 0;
    let share = clamp(strength * select(along, 1 - along, is_after), 0, 0.56);
    let added = (1u << STEPS_BIT) + (u32(SHARE_UNITS * share + 0.5) << (SHARE_BITS * select(toward, (toward + 2) % 4, is_after)));
    let number = number_of(one);
    // Few pixels get shares from more than two steps. More than three wouldn't fit.
    if ((atomicAdd(&shares[number], added) >> STEPS_BIT) >= MOST_STEPS) { atomicSub(&shares[number], added); }
  }
}

@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) id: vec3u) {
  let place = vec2i(id.xy);
  let own = each_edge(edges_at(place));
  if (dot(own, own.yzwx) == 0) { return; }
  let e = each_edge(edges_at(place + vec2i(1, 0)));
  let n = each_edge(edges_at(place + vec2i(0, -1)));
  let flat = score_steps(own, each_edge(edges_at(place + vec2i(-1, 0))), e, each_edge(edges_at(place + vec2i(2, 0))));
  // A steep edge is a flat one after a quarter turn: above is then on the right, and the right side is below.
  let steep = score_steps(own.wxyz, each_edge(edges_at(place + vec2i(0, 1))).wxyz, n.wxyz, each_edge(edges_at(place + vec2i(0, -2))).wxyz);
  let best_flat = max(flat.x, flat.y);
  let best_steep = max(steep.x, steep.y);
  let most = max(best_flat, best_steep);
  if (most <= 0) { return; }
  let is_flat = best_flat >= best_steep;
  let scores = select(steep, flat, is_flat);
  follow_step(place, is_flat, scores.x > scores.y, floor(clamp(4 - most, 0, 3)));
}
//#end

//#if THIRD
// The shares of the four neighbors at a corner that belongs to no long edge.
fn soften(own: vec4f, e: vec4f, s: vec4f, w: vec4f, n: vec4f) -> vec4f {
  var from = own;
  var most = 0.1;
  if (dot(own, own) == 2) {
    most = 0.075;
    from += 0.9 * vec4f(
      own.y * n.x * (1 - w.y) + own.w * s.x * (1 - w.w),
      own.z * e.y * (1 - n.z) + own.x * w.y * (1 - n.x),
      own.w * s.z * (1 - e.w) + own.y * n.z * (1 - e.y),
      own.x * w.w * (1 - s.x) + own.z * e.w * (1 - s.z));
  }
  // Where many edges meet, such as in small shapes, mix less.
  let around = dot(w.zyw + e.xyw + n.xzw + s.xyz, vec3f(1));
  return from * most * clamp(1.3 - 0.1 * around, 0, 1);
}
@fragment fn fs(@builtin(position) at: vec4f) -> @location(0) vec4f {
  let place = vec2i(at.xy);
  let own = textureLoad(frame, place, 0).rgb;
  let here = each_edge(edges_at(place));
  let given = shares[number_of(place)];
  let is_corner = dot(here, here.yzwx) != 0;
  if (given == 0 && !is_corner) { return vec4f(own, 1); }
  var sum = 1.8 / SHARE_UNITS * vec4f((vec4u(given) >> (SHARE_BITS * vec4u(0, 1, 2, 3))) & vec4u((1u << SHARE_BITS) - 1));
  var weight = 1.8 * f32(given >> STEPS_BIT);
  if (is_corner) {
    sum += 0.8 * soften(here, each_edge(edges_at(place + vec2i(1, 0))), each_edge(edges_at(place + vec2i(0, 1))), each_edge(edges_at(place + vec2i(-1, 0))), each_edge(edges_at(place + vec2i(0, -1))));
    weight += 0.8;
  }
  let last = vec2i(textureDimensions(frame)) - 1;
  let mixed = sum.x * textureLoad(frame, min(place + vec2i(1, 0), last), 0).rgb + sum.y * textureLoad(frame, min(place + vec2i(0, 1), last), 0).rgb
    + sum.z * textureLoad(frame, max(place - vec2i(1, 0), vec2i(0)), 0).rgb + sum.w * textureLoad(frame, max(place - vec2i(0, 1), vec2i(0)), 0).rgb;
  return vec4f(own + (mixed - dot(sum, vec4f(1)) * own) / weight, 1);
}
//#end
