//#if TESTS
//#else
//#if CURVES
// The outline of a letter or marker is a list of parabolas, each with a start, a control point and an end. Each goes only
// up or only down. The array `outlines` holds all outlines of the figure one after the other. `curve_at(i)` is its value `i`,
// and an outline begins at the number `outline`:
//
//     ┌─────────┬──────────────────────┬──────────────────────────┬─────────────────────┬────────────────────┐
//     │ how many│ the box around the   │ for each band: where its │ all pieces, 6 values│ where the pieces of│
//     │ pieces  │ outline: left, top,  │ list starts and how many │ for each            │ band 1 are, of band│
//     │         │ right and bottom     │ pieces it has            │                     │ 2, …               │
//     └─────────┴──────────────────────┴──────────────────────────┴─────────────────────┴────────────────────┘
//
// A *band* is a horizontal strip of the rectangle. A pixel reads only the pieces of the band that it lies in, a few of the 20 or more that a
// letter has. A band also has the pieces that lie up to half its height beyond it, which covers the whole pixel, if that is not higher than
// the band. So the rectangle is cut in several ways, and a pixel takes the lowest bands that are as high as itself:
//
//     1 band      2 bands      4 bands      8 bands       16 bands
//     number 0    1 and 2      3 to 6       7 to 14       15 to 30
const BANDS = 31u;
const FIRST_BAND = 5u;
const FIRST_PIECE = FIRST_BAND + 2 * BANDS;
struct Pieces { first: u32, count: u32 }
fn pieces_near(outline: u32, y: f32, height: f32) -> Pieces {
  let bands = exp2(clamp(floor(-log2(height)), 0, 4));
  let band = u32(bands - 1 + clamp(floor(y * bands), 0, bands - 1));
  let at = outline + FIRST_BAND + 2 * band;
  return Pieces(outline + u32(curve_at(at)), u32(curve_at(at + 1)));
}
fn all_pieces(outline: u32) -> Pieces {
  return Pieces(outline + FIRST_PIECE, u32(curve_at(outline)));
}
struct Piece { a: vec2f, c: vec2f, b: vec2f }
fn piece_at(i: u32) -> Piece {
  return Piece(
    vec2f(curve_at(i), curve_at(i + 1)),
    vec2f(curve_at(i + 2), curve_at(i + 3)),
    vec2f(curve_at(i + 4), curve_at(i + 5)),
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
    let p = piece_at(outline + u32(curve_at(near.first + k)));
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
//#end
//#end
