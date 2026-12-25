// A string that turns into another one: it melts into drops, which flow and become solid again as the letters of the other.
// Each string is one rectangle. For a pixel, the shader computes which share of a rectangle around it is ink. A larger
// rectangle gives rounder drops, and where there is enough ink, there is liquid.
//
// The array `strings` describes the strings of a text, and then its letters:
//
//     ┌─────────┬────────────────────────────────────────────────────────────┬──────────────────────────────────────┐
//     │ how many│ for each string: its first letter in the text, where its   │ for each letter: the lower left      │
//     │ strings │ letters begin in this array, how many it has, the lower left│ corner, the width and the height of  │
//     │         │ and the upper right corner of its box, how thick its strokes│ its rectangle, and where its outline │
//     │         │ are, and its levels: see `level_of`                        │ begins in `outlines`                 │
//     └─────────┴────────────────────────────────────────────────────────────┴──────────────────────────────────────┘
//
// All lengths are in the units of `markerspace`, from the anchor of the text and before it is turned.

struct Corner {
  @builtin(position) @invariant at: vec4f,
  @location(0) p: vec2f,
  @location(1) @interpolate(flat) string: u32,
}

// A string: its first letter in the text, its letters, its box, how thick its strokes are, and where its levels begin.
// The compiler of Windows takes `String` for a type of its own.
struct TextString { first: u32, letters: u32, count: u32, low: vec2f, high: vec2f, thick: f32, levels: u32 }
fn first_string(i: u32) -> TextString {
  let k = 1 + STRING_NUMBERS * i;
  return TextString(u32(strings_at(k)), u32(strings_at(k + 1)), u32(strings_at(k + 2)), vec2f(strings_at(k + 3), strings_at(k + 4)),
    vec2f(strings_at(k + 5), strings_at(k + 6)), strings_at(k + 7), k + 8);
}
fn second_string(i: u32) -> TextString {
  let k = 1 + STRING_NUMBERS * i;
  return TextString(u32(next_strings_at(k)), u32(next_strings_at(k + 1)), u32(next_strings_at(k + 2)), vec2f(next_strings_at(k + 3), next_strings_at(k + 4)),
    vec2f(next_strings_at(k + 5), next_strings_at(k + 6)), next_strings_at(k + 7), k + 8);
}
const STRING_NUMBERS = 8 + COLUMNS * SIZES;
fn height_of(a: TextString, b: TextString) -> f32 { return max(a.high.y - a.low.y, b.high.y - b.low.y); }

fn turn(q: vec4f, v: vec3f) -> vec3f { return v + 2 * cross(q.xyz, cross(q.xyz, v) + q.w * v); }

@vertex fn vs(@builtin(vertex_index) corner: u32, @builtin(instance_index) i: u32) -> Corner {
  var out: Corner;
  let a = first_string(i);
  let b = second_string(i);
  let room = 0.6 * height_of(a, b);
  out.p = mix(min(a.low, b.low) - room, max(a.high, b.high) + room, vec2f(f32(corner >> 1), f32(corner & 1)));
  let q = normalize(mix(rotation_at(a.first), next_rotation_at(b.first), plot.moment));
  let space = u32(plot.markerspace);
  let start = scene.from_clip[space] * (scene.to_clip[u32(plot.first_space)] * (plot.first_model * vec4f(position_at(a.first), 1)));
  let end = scene.from_clip[space] * to_clip(next_position_at(b.first));
  let anchor = mix(start.xyz / start.w, end.xyz / end.w, smoothstep(0, 1, plot.moment));
  out.at = scene.to_clip[space] * vec4f(anchor + turn(q, vec3f(out.p, 0)), 1);
  out.at.z = picture_depth(out.at.z, out.at.w, plot.depth_shift);
  out.string = i;
  return out;
}

// The outlines of the second text have numbers from here on.
const NEXT = 0x80000000u;
fn curve_at(i: u32) -> f32 {
  if (i >= NEXT) { return next_outlines_at(i - NEXT); }
  return outlines_at(i);
}

struct Letter { corner: vec2f, size: vec2f, outline: u32 }
fn letter_of(at: u32, is_next: bool) -> Letter {
  if (is_next) {
    return Letter(vec2f(next_strings_at(at), next_strings_at(at + 1)), vec2f(next_strings_at(at + 2), next_strings_at(at + 3)), NEXT + u32(next_strings_at(at + 4)));
  }
  return Letter(vec2f(strings_at(at), strings_at(at + 1)), vec2f(strings_at(at + 2), strings_at(at + 3)), u32(strings_at(at + 4)));
}

// The share of a rectangle around `p` that the letters of a string cover.
fn ink_in(string: TextString, is_next: bool, p: vec2f, size: vec2f) -> f32 {
  var sum = 0.0;
  for (var k = 0u; k < string.count; k++) {
    let letter = letter_of(string.letters + 5 * k, is_next);
    let low = p - 0.5 * size - letter.corner;
    if (any(low > letter.size) || any(low + size < vec2f(0)) || any(letter.size <= vec2f(0))) { continue; }
    let share = size / letter.size;
    let uv = low / letter.size;
    sum += covered_share(letter.outline, vec2f(uv.x, 1 - uv.y - share.y), share);
  }
  return sum;
}

// How far the string has melted and become the other one at a place. The left end of the string melts first.
struct Moment { heat: f32, mixed: f32 }
fn moment_at(a: TextString, b: TextString, x: f32) -> Moment {
  let left = min(a.low.x, b.low.x);
  let late = clamp((x - left) / (max(a.high.x, b.high.x) - left), 0, 1);
  let time = clamp(1.3 * plot.moment - 0.3 * late, 0, 1);
  return Moment(smoothstep(0, 0.42, time) * (1 - smoothstep(0.58, 1, time)), smoothstep(0.36, 0.64, time));
}
// The size of the drops. Drops much larger than the strokes are thick would swallow thin letters.
fn round_of(a: TextString, b: TextString, moment: Moment) -> f32 {
  return moment.heat * min(1.5 * mix(a.thick, b.thick, moment.mixed), LARGEST * height_of(a, b));
}

// How much ink makes a liquid at a place of a string, so that the drops cover the picture there as much as the letters do. A
// melting text then looks as heavy as one at rest. Julia computes the levels: see `levels` in `describe.jl`. They are for
// COLUMNS places from the left end of the string to the right one, and at each place for SIZES sizes of the drops.
const COLUMNS = 9u;
const SIZES = 4u;
// The largest drops, as a share of the height of the string.
const LARGEST = 0.14;
fn stored_level(string: TextString, is_next: bool, column: u32, size: u32) -> f32 {
  // The edge of a letter at rest is where half of the surroundings is ink.
  if (size == 0) { return 0.5; }
  let at = string.levels + SIZES * column + size - 1;
  if (is_next) { return next_strings_at(at); }
  return strings_at(at);
}
fn level_of(string: TextString, is_next: bool, along: f32, round: f32) -> f32 {
  let column = clamp(along, 0, 1) * f32(COLUMNS - 1);
  let size = clamp(round / (LARGEST * (string.high.y - string.low.y)), 0, 1) * f32(SIZES);
  let c = min(u32(column), COLUMNS - 2);
  let k = min(u32(size), SIZES - 1);
  let left = mix(stored_level(string, is_next, c, k), stored_level(string, is_next, c, k + 1), size - f32(k));
  let right = mix(stored_level(string, is_next, c + 1, k), stored_level(string, is_next, c + 1, k + 1), size - f32(k));
  return mix(left, right, column - f32(c));
}

// The two strings as one liquid: where its left end is and how wide it is, how far it has become the second string, the size of
// its drops, and the level of each string.
struct Liquid { left: f32, width: f32, mixed: f32, round: f32, levels: vec2f }
fn liquid_at(a: TextString, b: TextString, x: f32, moment: Moment) -> Liquid {
  let round = round_of(a, b, moment);
  // It flows from the width of one string to that of the other.
  let left = mix(a.low.x, b.low.x, moment.mixed);
  let width = mix(a.high.x, b.high.x, moment.mixed) - left;
  let along = (x - left) / width;
  return Liquid(left, width, moment.mixed, round, vec2f(level_of(a, false, along, round), level_of(b, true, along, round)));
}
// The shares of the surroundings of `p` that are ink of the first and of the second string.
fn ink_at(a: TextString, b: TextString, p: vec2f, wide: vec2f, liquid: Liquid) -> vec2f {
  let width_a = max(a.high.x - a.low.x, 1e-3);
  let width_b = max(b.high.x - b.low.x, 1e-3);
  // Nine rectangles that overlap, one in the middle and eight around it, make round drops.
  var ink = vec2f(0);
  let samples = select(9, 1, liquid.round <= 0);
  for (var k = 0; k < samples; k++) {
    let turn = 0.7853982 * f32(k);
    let o = select(vec2f(cos(turn), sin(turn)), vec2f(0), k == 0);
    let q = p + 0.55 * liquid.round * o;
    let along = (q.x - liquid.left) / liquid.width;
    if (liquid.mixed < 1) { ink.x += ink_in(a, false, vec2f(a.low.x + along * width_a, q.y), wide * vec2f(width_a / liquid.width, 1)); }
    if (liquid.mixed > 0) { ink.y += ink_in(b, true, vec2f(b.low.x + along * width_b, q.y), wide * vec2f(width_b / liquid.width, 1)); }
  }
  return ink / f32(samples);
}
// More than 1 where there is liquid. Halfway between the strings, a place counts that has much of one of them or some of both. With
// this power, the liquid covers about as much as the mean of the two strings.
const POWER = 2.0;
fn fullness(ink: vec2f, liquid: Liquid) -> f32 {
  let full = pow(max(ink / liquid.levels, vec2f(0)), vec2f(POWER));
  return pow(mix(full.x, full.y, liquid.mixed), 1 / POWER);
}

@fragment fn fs(in: Corner) -> Painted {
  var out: Painted;
  let a = first_string(in.string);
  let b = second_string(in.string);
  let pixel = max(fwidth(in.p), vec2f(1e-6));
  let moment = moment_at(a, b, in.p.x);
  let liquid = liquid_at(a, b, in.p.x, moment);
  let wide = pixel + liquid.round;
  let ink = ink_at(a, b, in.p, wide, liquid);
  let letters = clamp(mix(ink.x, ink.y, liquid.mixed), 0, 1);
  let full = fullness(ink, liquid);
  // From one pixel to the next, the fullness can't change by more than this.
  let most = max(pixel.x / wide.x, pixel.y / wide.y) / min(liquid.levels.x, liquid.levels.y);
  var edge = select(0.0, 1.0, full > 1);
  if (liquid.round <= 0) {
    edge = letters;
  } else if (abs(full - 1) < most) {
    // Near the edge of the liquid, how fast the fullness changes gives an edge that is one pixel wide. `dpdx` is wrong where the
    // two triangles of the rectangle meet.
    let change = vec2f(
      fullness(ink_at(a, b, in.p + vec2f(pixel.x, 0), wide, liquid), liquid),
      fullness(ink_at(a, b, in.p + vec2f(0, pixel.y), wide, liquid), liquid),
    ) - full;
    edge = clamp((full - 1) / max(length(change), 0.1 * most) + 0.5, 0, 1);
    edge = mix(letters, edge, smoothstep(0, 0.1, moment.heat));
  }
  var color = mix(color_at(a.first), next_color_at(b.first), moment.mixed);
  color.a *= plot.presence;
  color = vec4f(color.rgb, color.a * edge);
  //#if PAINTED
  color = repaint(color, color.a, in.at, vec2f(0), in.string);
  //#end
  if (color.a <= 0.001) { discard; }
  paint(&out, color, in.at.z);
  return out;
}
