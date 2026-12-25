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
// `pixels` has the depth of each pixel of the scene, row by row, and then the number of its marker plus 1, or 0. With `SOME_LARGE`, the markers
// that cover too many pixels get a bit in `bits`, and are drawn as rectangles: see `lists.wgsl`.

//#if FIRST
// Each invocation empties 32 pixels, four at a time, and as many words of the bits.
@compute @workgroup_size(64) fn main(@builtin(global_invocation_id) id: vec3u) {
  let half = arrayLength(&pixels) / 2;
  for (var i = 8 * id.x; i < min(8 * id.x + 8, half); i++) {
    pixels[i] = vec4u(0xffffffffu);
    pixels[half + i] = vec4u(0);
  }
  //#if SOME_LARGE
  for (var i = 32 * id.x; i < min(32 * id.x + 32, 32 * (arrayLength(&bits) / 66)); i++) { bits[i] = 0; }
  //#end
}
//#else
fn pixel_count() -> u32 { return arrayLength(&pixels) / 2; }

//#if DEPTH
struct Corner { @builtin(position) at: vec4f }
@vertex fn vs(@builtin(vertex_index) corner: u32) -> Corner {
  return Corner(vec4f(vec2f(f32(corner >> 1), f32(corner & 1)) * 2 - 1, 0, 1));
}
@fragment fn fs(in: Corner) -> Painted {
  let place = vec2u(in.at.xy - scene.corner);
  let i = place.y * u32(scene.size.x) + place.x;
  let marker = pixels[pixel_count() + i];
  if (marker == 0) { discard; }
  var out: Painted;
  out.color = vec4f(final_color(color_at(marker - 1)).rgb, 1);
  out.depth = bitcast<f32>(pixels[i]);
  return out;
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
  // A marker always covers the same number of pixels, wherever it lies between them, and at least one.
  let sides = max(round(0.5 * plot.filled * size * scene.size * abs(vec2f(markerspace[0].x, markerspace[1].y)) / center.w), vec2f(1));
  let first = round((vec2f(0.5, -0.5) * center.xy / center.w + 0.5) * scene.size - 0.5 * sides);
  let low = max(first, vec2f(0));
  let high = min(first + sides, scene.size);
  if (any(low >= high)) { return; }
  //#if SOME_LARGE
  if (any(sides > vec2f(MOST_PIXELS))) {
    //#if SECOND
    atomicOr(&bits[piece / 32], 1u << (piece % 32));
    //#end
    return;
  }
  //#end
  // The order of these bits is that of the depths, because no depth is negative.
  let own = bitcast<u32>(depth);
  for (var y = u32(low.y); y < u32(high.y); y++) {
    for (var x = u32(low.x); x < u32(high.x); x++) {
      let i = y * u32(scene.size.x) + x;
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
