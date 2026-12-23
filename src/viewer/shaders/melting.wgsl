// A string that turns into another one: it melts into drops, which flow and become solid again as the letters of the other.
// Each string is one rectangle. For a pixel, the shader computes which share of a rectangle around it is ink. A larger
// rectangle gives rounder drops, and where there is enough ink, there is liquid.
//
// The array `strings` describes the strings of a text, and then its letters:
//
//     ┌─────────┬───────────────────────────────────────────────────────────┬──────────────────────────────────────┐
//     │ how many│ for each string: its first letter in the text, where its   │ for each letter: the lower left      │
//     │ strings │ letters begin in this array, how many it has, the lower left│ corner, the width and the height of  │
//     │         │ and the upper right corner of its box, how thick its strokes│ its rectangle, and where its outline │
//     │         │ are, and which share of the box is ink                     │ begins in `outlines`                 │
//     └─────────┴───────────────────────────────────────────────────────────┴──────────────────────────────────────┘
//
// All lengths are in the units of `markerspace`, from the anchor of the text and before it is turned.

struct Corner {
  @builtin(position) @invariant at: vec4f,
  @location(0) p: vec2f,
  @location(1) @interpolate(flat) string: u32,
  @location(2) @interpolate(flat) first_color: vec4f,
  @location(3) @interpolate(flat) second_color: vec4f,
  // How much ink makes a liquid here: see `level_near`.
  @location(4) level: f32,
}

// A string: its letters, its box, how thick its strokes are and which share of the box is ink.
// The compiler of Windows takes `String` for a type of its own.
struct TextString { letters: u32, count: u32, low: vec2f, high: vec2f, thick: f32, ink: f32 }
fn first_string(i: u32) -> TextString {
  let k = 1 + 9 * i;
  return TextString(u32(strings_at(k + 1)), u32(strings_at(k + 2)), vec2f(strings_at(k + 3), strings_at(k + 4)),
    vec2f(strings_at(k + 5), strings_at(k + 6)), strings_at(k + 7), strings_at(k + 8));
}
fn second_string(i: u32) -> TextString {
  let k = 1 + 9 * i;
  return TextString(u32(next_strings_at(k + 1)), u32(next_strings_at(k + 2)), vec2f(next_strings_at(k + 3), next_strings_at(k + 4)),
    vec2f(next_strings_at(k + 5), next_strings_at(k + 6)), next_strings_at(k + 7), next_strings_at(k + 8));
}
fn height_of(a: TextString, b: TextString) -> f32 { return max(a.high.y - a.low.y, b.high.y - b.low.y); }

fn turn(q: vec4f, v: vec3f) -> vec3f { return v + 2 * cross(q.xyz, cross(q.xyz, v) + q.w * v); }

@vertex fn vs(@builtin(vertex_index) corner: u32, @builtin(instance_index) i: u32) -> Corner {
  var out: Corner;
  let a = first_string(i);
  let b = second_string(i);
  let one = u32(strings_at(1 + 9 * i));
  let other = u32(next_strings_at(1 + 9 * i));
  let room = 0.6 * height_of(a, b);
  let low = min(a.low, b.low);
  let high = max(a.high, b.high);
  // The rectangle has corners all along the string, because each works out the level around it:
  //
  //     1──3──5──7──9─ … ─19─21
  //     │ ╲│ ╲│ ╲│ ╲│       │ ╲│       the string goes from corner 2 to corner 19
  //     0──2──4──6──8─ … ─18─20
  let column = i32(corner >> 1);
  let step = clamp(column - 1, 0, PARTS);
  let x = mix(low.x, high.x, f32(step) / f32(PARTS));
  out.level = level_near(a, b, x);
  out.p = vec2f(x + select(0, room, column == PARTS + 2) - select(0, room, column == 0), select(low.y - room, high.y + room, (corner & 1) == 1));
  let anchor = mix(position_at(one), next_position_at(other), smoothstep(0, 1, plot.moment));
  let q = normalize(mix(rotation_at(one), next_rotation_at(other), plot.moment));
  let space = u32(plot.markerspace);
  var place = scene.from_clip[space] * to_clip(anchor);
  out.at = scene.to_clip[space] * vec4f(place.xyz / place.w + turn(q, vec3f(out.p, 0)), 1);
  out.at.z = picture_depth(out.at.z, out.at.w, plot.depth_shift);
  out.string = i;
  out.first_color = color_at(one);
  out.second_color = next_color_at(other);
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
  return moment.heat * min(1.5 * mix(a.thick, b.thick, moment.mixed), 0.14 * height_of(a, b));
}

// The share of the surroundings of `p` that is ink. `mixed` says how far the liquid has become the second string.
fn ink_at(a: TextString, b: TextString, p: vec2f, round: f32, wide: vec2f, mixed: f32) -> f32 {
  // The liquid flows from the width of one string to that of the other.
  let left = mix(a.low.x, b.low.x, mixed);
  let width = mix(a.high.x, b.high.x, mixed) - left;
  let width_a = max(a.high.x - a.low.x, 1e-3);
  let width_b = max(b.high.x - b.low.x, 1e-3);
  // Nine rectangles that overlap, one in the middle and eight around it, make round drops.
  var ink = 0.0;
  let samples = select(9, 1, round <= 0);
  for (var k = 0; k < samples; k++) {
    let turn = 0.7853982 * f32(k);
    let o = select(vec2f(cos(turn), sin(turn)), vec2f(0), k == 0);
    let weight = 1 / f32(samples);
    let q = p + 0.55 * round * o;
    let along = (q.x - left) / width;
    if (mixed < 1) { ink += weight * (1 - mixed) * ink_in(a, false, vec2f(a.low.x + along * width_a, q.y), wide * vec2f(width_a / width, 1)); }
    if (mixed > 0) { ink += weight * mixed * ink_in(b, true, vec2f(b.low.x + along * width_b, q.y), wide * vec2f(width_b / width, 1)); }
  }
  return ink;
}

// How much ink makes a liquid around `middle`. The drops cover the picture there as much as the ink of the two strings does,
// so that a melting text looks as heavy as the letters. The shader looks at many places within an eighth of the string on
// both sides, and counts how many have how much ink:
//
//     places    ▌
//               ▌ ▖         ┊ the places with more ink than this
//               ▌ ▌ ▖     ▗ ┊ ▗ ▖ ▖    are as many as all the ink fills
//               ▌ ▌ ▌ ▌ ▌ ▌ ┊ ▌ ▌ ▌
//     ink       0          level    1
//
// One level for the whole string would swallow a thin letter beside thick ones.
const PARTS = 8;
const LEVELS = 40;
const ACROSS = 16;
const UP = 16;
fn level_near(a: TextString, b: TextString, middle: f32) -> f32 {
  var places: array<f32, LEVELS>;
  let room = 0.14 * height_of(a, b);
  let part = (max(a.high.x, b.high.x) - min(a.low.x, b.low.x)) / f32(PARTS);
  let low = vec2f(middle - part, min(a.low.y, b.low.y) - room);
  let size = vec2f(2 * part, max(a.high.y, b.high.y) + room - low.y);
  var all = 0.0;
  for (var i = 0; i < ACROSS * UP; i++) {
    // Each row starts a little further to the right, so that the places miss no upright stroke.
    let across = (f32(i % ACROSS) + fract(0.618 * f32(i / ACROSS))) / f32(ACROSS);
    let p = low + size * vec2f(across, (f32(i / ACROSS) + 0.5) / f32(UP));
    let moment = moment_at(a, b, p.x);
    let round = round_of(a, b, moment);
    // Letters at rest look the same with any level.
    if (round <= 0) { continue; }
    let ink = ink_at(a, b, p, round, vec2f(round), moment.mixed);
    all += ink;
    places[clamp(i32(ink * f32(LEVELS)), 0, LEVELS - 1)] += 1;
  }
  var above = 0.0;
  for (var k = LEVELS - 1; k > 0; k--) {
    if (above + places[k] >= all) {
      return min((f32(k) + 1 - (all - above) / max(places[k], 1)) / f32(LEVELS), 0.5);
    }
    above += places[k];
  }
  return 0.5;
}
@fragment fn fs(in: Corner) -> Painted {
  var out: Painted;
  let a = first_string(in.string);
  let b = second_string(in.string);
  let pixel = max(fwidth(in.p), vec2f(1e-6));
  let moment = moment_at(a, b, in.p.x);
  let round = round_of(a, b, moment);
  let level = in.level;
  let wide = pixel + round;
  let ink = ink_at(a, b, in.p, round, wide, moment.mixed);
  // From one pixel to the next, the ink can't change by more than this.
  let most = max(pixel.x / wide.x, pixel.y / wide.y);
  var edge = select(0.0, 1.0, ink > level);
  if (round <= 0) {
    edge = clamp(ink, 0, 1);
  } else if (abs(ink - level) < most) {
    // Near the edge of the liquid, how fast the ink changes gives an edge that is one pixel wide. `dpdx` is wrong where the
    // two triangles of the rectangle meet.
    let change = vec2f(
      ink_at(a, b, in.p + vec2f(pixel.x, 0), round, wide, moment.mixed),
      ink_at(a, b, in.p + vec2f(0, pixel.y), round, wide, moment.mixed),
    ) - ink;
    let liquid = clamp((ink - level) / max(length(change), 0.1 * most) + 0.5, 0, 1);
    edge = mix(clamp(ink, 0, 1), liquid, smoothstep(0, 0.1, moment.heat));
  }
  let color = mix(in.first_color, in.second_color, moment.mixed);
  if (color.a * edge <= 0.001) { discard; }
  paint(&out, vec4f(color.rgb, color.a * edge), in.at.z);
  return out;
}
