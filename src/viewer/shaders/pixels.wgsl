// Draw the markers `FastPixel()` without triangles. A graphics card needs four corners and two triangles for a square marker, which takes most of
// the time if it covers only a few pixels. Here a computation finds the pixels of each marker and writes the nearest marker into each one:
//
//     FIRST     empty all pixels
//     SECOND    each marker writes its depth, and the smallest one stays        depths:   .  0.4  0.4   .   0.7
//     THIRD     the marker that has the depth of a pixel writes its number      markers:  .   3    3    .    8
//
// Then one rectangle over the whole scene gives each pixel the color and the depth of its marker. So the plot hides other plots, and they hide
// it, as if the markers had been drawn one by one.
//
// Almost all of the time goes into writing to places all over the memory. So if a plot has many markers of the same size, each one writes only its
// first pixel, the one at the top left (`ONE_PIXEL`). For markers of 2 x 2 pixels, the rectangle then takes the nearest of the four markers
// that begin at a pixel, left of it, above it, or both:
//
//     written:   3  .  .        shown:   3  3  .
//                .  8  .                 3  8  8        8 is nearer than 3
//                .  .  .                 .  8  8
//
// For larger markers, two more computations find the nearest one (`SPREADS`), first along each row and then along each column:
//
//     written:   3  .  .  .  .        rows:   3  3  3  .  .        columns:   3  3  3  .  .
//                .  8  .  .  .                .  8  8  8  .                   3  8  8  8  .
//                .  .  .  .  .                .  .  .  .  .                   3  8  8  8  .
//                .  .  .  .  .                .  .  .  .  .                   .  8  8  8  .
//
// `pixels` has the depth of each pixel, row by row, and then the number of its marker plus 1, or 0. `MARGIN` more columns at the left and rows
// at the top are for the markers that begin outside of the scene. With `SPREADS`, the results of the two computations follow: for each pixel, the
// one where the nearest marker begins. With `SOME_LARGE`, the markers that cover too many pixels get a bit in `bits`, and are drawn as
// rectangles: see `lists.wgsl`.

//#if FIRST
// Each invocation empties 32 pixels, four at a time, and as many words of the bits.
@compute @workgroup_size(64) fn main(@builtin(global_invocation_id) id: vec3u) {
  //#if SPREADS
  let half = arrayLength(&pixels) / 4;
  //#else
  let half = arrayLength(&pixels) / 2;
  //#end
  for (var i = 8 * id.x; i < min(8 * id.x + 8, half); i++) {
    pixels[i] = vec4u(0xffffffffu);
    pixels[half + i] = vec4u(0);
  }
  //#if SOME_LARGE
  for (var i = 32 * id.x; i < min(32 * id.x + 32, 32 * (arrayLength(&bits) / 66)); i++) { bits[i] = 0; }
  //#end
}
//#else
//#if SPREADS
fn pixel_count() -> u32 { return arrayLength(&pixels) / 4; }
const MARGIN = 15i;
//#else
fn pixel_count() -> u32 { return arrayLength(&pixels) / 2; }
const MARGIN = 3i;
//#end
const EMPTY = 0xffffffffu;
fn index_of(pixel: vec2i) -> u32 { return u32((pixel.y + MARGIN) * (i32(scene.size.x) + MARGIN) + pixel.x + MARGIN); }
// How many pixels a marker of this size covers: always the same number, wherever it lies between them, and at least one.
fn sides_of(size: vec2f, w: f32) -> vec2f {
  let markerspace = scene.to_clip[u32(plot.markerspace)];
  return max(round(0.5 * plot.filled * abs(plot.scale.xy * size) * scene.size * abs(vec2f(markerspace[0].x, markerspace[1].y)) / w), vec2f(1));
}
fn sides_of_all() -> vec2u { return vec2u(sides_of(plot.size, scene.to_clip[u32(plot.markerspace)][3].w)); }

//#if DEPTH
struct Corner { @builtin(position) at: vec4f }
@vertex fn vs(@builtin(vertex_index) corner: u32) -> Corner {
  return Corner(vec4f(vec2f(f32(corner >> 1), f32(corner & 1)) * 2 - 1, 0, 1));
}
@fragment fn fs(in: Corner) -> Painted {
  let place = vec2i(in.at.xy - scene.corner);
  //#if SPREADS
  let nearest = pixels[3 * pixel_count() + index_of(place)];
  let depth = pixels[nearest];
  //#else
  var nearest = index_of(place);
  var depth = pixels[nearest];
  //#if ONE_PIXEL
  let sides = vec2i(sides_of_all());
  for (var y = 0; y < sides.y; y++) {
    let row = index_of(place - vec2i(0, y));
    for (var x = select(0, 1, y == 0); x < sides.x; x++) {
      let i = row - u32(x);
      let own = pixels[i];
      // Of two markers at the same depth, the later one is on top.
      if (own < depth || (own == depth && own != EMPTY && pixels[pixel_count() + i] > pixels[pixel_count() + nearest])) {
        nearest = i;
        depth = own;
      }
    }
  }
  //#end
  //#end
  if (depth == EMPTY) { discard; }
  let marker = pixels[pixel_count() + nearest];
  var out: Painted;
  out.color = vec4f(final_color(color_at(marker - 1)).rgb, 1);
  out.depth = bitcast<f32>(depth);
  return out;
}
//#else
//#if MERGES
// A line of pixels: a row, or with `DOWN` a column. `along` is the place in it.
fn cell_at(along: u32, line: u32) -> u32 {
  let columns = u32(scene.size.x) + u32(MARGIN);
  //#if DOWN
  return along * columns + line;
  //#else
  return line * columns + along;
  //#end
}
// The pixel where the nearest marker begins that reaches this place so far, and its depth.
fn nearest_at(along: u32, line: u32) -> vec2u {
  var i = cell_at(along, line);
  //#if DOWN
  i = pixels[2 * pixel_count() + i];
  //#end
  return vec2u(i, pixels[i]);
}
// Of two markers at the same depth, the later one is on top.
fn nearer(a: vec2u, b: vec2u) -> vec2u {
  if (b.y < a.y || (b.y == a.y && b.y != EMPTY && pixels[pixel_count() + b.x] > pixels[pixel_count() + a.x])) { return b; }
  return a;
}
var<private> from_before: array<vec2u, 17>;
@compute @workgroup_size(8, 8) fn main(@builtin(global_invocation_id) id: vec3u) {
  let size = vec2u(scene.size) + u32(MARGIN);
  //#if DOWN
  let side = min(sides_of_all().y, 16);
  let ends = size.yx;
  let results = 3 * pixel_count();
  //#else
  let side = min(sides_of_all().x, 16);
  let ends = size;
  let results = 2 * pixel_count();
  //#end
  let start = id.x * side;
  if (start >= ends.x || id.y >= ends.y) { return; }
  var nearest = nearest_at(start, id.y);
  from_before[side] = nearest;
  for (var k = side - 1; k > 0; k--) {
    from_before[k] = from_before[k + 1];
    if (start > 0) { from_before[k] = nearer(from_before[k], nearest_at(start - side + k, id.y)); }
  }
  for (var k = 0u; k < side && start + k < ends.x; k++) {
    if (k > 0) { nearest = nearer(nearest, nearest_at(start + k, id.y)); }
    pixels[results + cell_at(start + k, id.y)] = nearer(nearest, from_before[k + 1]).x;
  }
}
//#else
// Each group has 64 markers, and each row of groups 65535 groups, the most that a browser allows.
@compute @workgroup_size(64) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  let piece = 64 * (65535 * group.y + group.x) + local;
  if (piece >= position_count()) { return; }
  let point = position_at(piece);
  let size = abs(plot.scale.xy * size_at(piece));
  if (!is_point(point) || any(size < vec2f(1e-9))) { return; }
  // The center is that of the shader for markers, `shapes.wgsl`, in fewer steps: the marker is not turned, so its sides are those of the screen.
  let markerspace = scene.to_clip[u32(plot.markerspace)];
  let clip = to_clip(point);
  let from = scene.from_clip[u32(plot.markerspace)];
  let shift = plot.scale * marker_offset_at(piece) + vec3f(plot.scale.xy * (offset_at(piece) + 0.5 * size_at(piece)), 0);
  let center = clip / dot(vec4f(from[0].w, from[1].w, from[2].w, from[3].w), clip) + markerspace * vec4f(shift, 0);
  if (!(center.w > 1e-5)) { return; }
  let depth = piece_depth(piece, picture_depth(center.z, center.w, plot.depth_shift), center.w) / center.w;
  if (!(depth >= 0 && depth <= 1)) { return; }
  let sides = sides_of(size_at(piece), center.w);
  let first = round((vec2f(0.5, -0.5) * center.xy / center.w + 0.5) * scene.size - 0.5 * sides);
  var low = max(first, vec2f(0));
  var high = min(first + sides, scene.size);
  if (any(low >= high)) { return; }
  //#if SOME_LARGE
  if (any(sides > vec2f(MOST_PIXELS))) {
    //#if SECOND
    atomicOr(&bits[piece / 32], 1u << (piece % 32));
    //#end
    return;
  }
  //#end
  //#if ONE_PIXEL
  low = first;
  high = first + 1;
  //#end
  // The order of these bits is that of the depths, because no depth is negative.
  let own = bitcast<u32>(depth);
  for (var y = i32(low.y); y < i32(high.y); y++) {
    for (var x = i32(low.x); x < i32(high.x); x++) {
      let i = index_of(vec2i(x, y));
      //#if SECOND
      if (own < atomicLoad(&pixels[i]) && !shows_nothing(color_at(piece))) { atomicMin(&pixels[i], own); }
      //#else
      // The two computations may round a depth in another way. Of two markers at the same depth, the later one is on top.
      if (own <= atomicLoad(&pixels[i]) + 2 && !shows_nothing(color_at(piece))) { atomicMax(&pixels[pixel_count() + i], piece + 1); }
      //#end
    }
  }
}
// The longest side of a marker that is written here, as in `large.jl`.
const MOST_PIXELS = 4f;
//#end
//#end
//#end
