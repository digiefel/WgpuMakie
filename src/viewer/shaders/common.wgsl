// What the shaders of all kinds of plot share. The core writes the lines before these: the uniform `plot` with the
// attributes that have one value, and a function such as `size_at(i)` for each attribute that can have many.

struct Scene {
  // From each space to the picture: that of the data, of pixels, from 0 to 1, of the picture itself, and that of the
  // data after its camera has turned it, for markers that face the camera.
  to_clip: array<mat4x4f, 5>,
  from_clip: array<mat4x4f, 5>,
  // The size of the scene in pixels, and the pixels of a unit of the figure.
  size: vec2f,
  // Where the scene begins in the picture: its left and top edges in pixels.
  corner: vec2f,
  px: f32,
  //#if LIT
  light_count: f32,
  ambient: vec4f,
  lights: array<Light, 64>,
  //#end
}
//#if LIT
// See `Scene` in `figure.jl`. The fourth numbers are those after `_and_`. With `vec3f` in this struct, every shader with light took 70 ms longer to compile
// on a Mac.
struct Light {
  color_and_kind: vec4f,
  place_and_first: vec4f,
  direction_and_second: vec4f,
  side: vec4f,
  other_side: vec4f,
}
//#end
@group(0) @binding(0) var<uniform> scene: Scene;

// A shader can draw several plots of which only some have a feature, such as a colormap. `//#if VALUES` then has what those with one need, and the `//#else`
// that belongs to it what the others need, and both parts are in the shader. So a part that does harm to the others asks with `uses(VALUES)` or
// `lacks(VALUES)` which plot this is. In a shader for one plot alone, the answer is always yes, because the shader has only the part for that plot.

fn to_clip(p: vec3f) -> vec4f { return scene.to_clip[u32(plot.space)] * (plot.model * vec4f(p, 1)); }
fn to_pixels(clip: vec4f) -> vec2f { return (0.5 * clip.xy / clip.w + 0.5) * scene.size; }
fn to_screen(clip: vec4f) -> vec2f { return (vec2f(0.5, -0.5) * clip.xy / clip.w + 0.5) * scene.size; }
fn turn(q: vec4f, v: vec3f) -> vec3f { return v + 2 * cross(q.xyz, cross(q.xyz, v) + q.w * v); }

// A missing point is NaN or infinite.
fn is_point(p: vec3f) -> bool { return all(p == p) && all(abs(p) < vec3f(1e30)); }
struct Block { low: vec3f, flags: u32, high: vec3f, extra: u32 }
const BLOCK_READY = 1u;
const BLOCK_GAP = 2u;

// How many whole pixels a side of a marker `FastPixel()` covers, at least one, and the first pixel of each side, for a marker with its center at `center`. The
// small number decides for all shaders alike when the side of a marker lies in the middle of a pixel, where each would round in its own way.
fn whole_sides(pixels: vec2f) -> vec2f { return max(floor(pixels + 0.501), vec2f(1)); }
fn first_pixel(center: vec4f, sides: vec2f) -> vec2f { return floor(to_screen(center) - 0.5 * sides + 0.501); }

// The depth in the picture, from 0 to `w`. `z` is the depth of Makie's cameras, from -w to w. A point at the very edge of
// what the camera shows stays in the picture, whichever way the numbers are rounded: Makie puts labels there. A plot with `overdraw` is in front of all others.
fn picture_depth(z: f32, w: f32, shift: f32) -> f32 {
  let depth = 0.5 * z + 0.5 * w + w * shift;
  let shown = clamp(depth, 0, max(w, 0));
  if (abs(depth - shown) > 1e-6 * w) { return depth; }
  return select(shown, 0, plot.overdraw > 0);
}

// The depth of a corner of a piece, from 0 to `w`: that of `picture_depth`, or the layer of the piece. Makie has flat plots, such as those of a 2D axis,
// all at one depth, and draws what comes later over the rest. If a figure has many pieces there, each one gets a *layer*,
// its number in the order of drawing, and a higher layer is nearer: see `large.jl`.
fn has_layers() -> bool { return plot.layers.x >= 0; }
fn piece_depth(piece: u32, z: f32, w: f32, shift: f32) -> f32 {
  if (!has_layers() || plot.overdraw > 0) { return picture_depth(z, w, shift); }
  // Decimal numbers next to each other differ by 1 in their bits, so each of 200 million layers has a depth of its own, four
  // such steps nearer than the layer below.
  return bitcast<f32>(0x3f7ffff0u - 4u * (65536u * u32(plot.layers.x) + u32(plot.layers.y) + piece)) * w;
}
// The depth that decides how much a transparent color counts. That of a plot with `overdraw` counts as one in the middle, because 21 layers at depth 0 are too much
// for the numbers of the picture.
fn depth_without_layers(z: f32) -> f32 { return select(select(z, plot.layers.z, has_layers()), 0.5, plot.overdraw > 0); }

// What the graphics card gives each corner of a piece.
struct Given {
  @builtin(vertex_index) corner: u32,
  // The number of the piece. If a draw has a first instance, never give this a name with `let`: for DirectX, wgpu (naga 29) then adds the first instance twice.
  @builtin(instance_index) instance: u32,
  //#if ORDERED
  // Pieces that are drawn in the order of their distance come in several *runs*, and this is the place of the first piece of the run: see `order.wgsl`.
  @location(0) start: u32,
  //#end
}
//#if ORDERED
const RUNS = 256u;
//#end
// The piece that is drawn as number `i` of `count`. If a large plot leaves out some of its pieces, `list` has the others: their count, and then
// their numbers. `DROPPED` stands for one that is not drawn after all.
const DROPPED = 0xffffffffu;
fn drawn(given: Given, i: u32, count: u32) -> u32 {
  //#if ORDERED
  return list[RUNS + given.start + i];
  //#else
  //#if TESTS
  //#else
  //#if LISTED
  if (uses(LISTED)) {
    //#if THINNED
    let head = wave1[0];
    if ((head & 0x80000000u) != 0u) { return (head & 0x7fffffffu) - 1u - i; }
    return wave1[1u + i];
    //#else
    return list[1 + i];
    //#end
  }
  //#end
  //#end
  //#if SEE_THROUGH
  // Soft edges mix with what is behind them, so those of the nearest piece come last.
  return i;
  //#else
  return select(i, count - 1 - i, plot.last_first > 0);
  //#end
  //#end
}

// A corner outside of the picture, for a piece that is not drawn.
const NOWHERE = vec4f(2, 2, 2, 1);

//#if CUT
// How far a point of the plot lies inside of a clip plane, negative outside.
fn inside_plane(p: vec3f, k: u32) -> f32 { return beyond_plane((plot.model * vec4f(p, 1)).xyz, k); }
// The same for a point that `model` has moved already.
fn beyond_plane(p: vec3f, k: u32) -> f32 {
  let plane = clip_planes_at(k);
  return dot(p, plane.xyz) - plane.w;
}
fn is_cut(p: vec3f) -> bool {
  for (var k = 0u; k < clip_planes_count(); k++) {
    if (beyond_plane(p, k) < 0) { return true; }
  }
  return false;
}
//#end

//#if LIT
// Turn the normal of a surface as `model` turns the surface. Its length has no meaning.
fn normal_in_scene(n: vec3f) -> vec3f {
  let sides = mat3x3f(plot.model[0].xyz, plot.model[1].xyz, plot.model[2].xyz);
  let x = cross(sides[1], sides[2]);
  let turned = x * n.x + cross(sides[2], sides[0]) * n.y + cross(sides[0], sides[1]) * n.z;
  return turned * sign(dot(sides[0], x));
}
//#end

//#if VALUES
// The color of a value: its place in the colormap, or the color for values below, above or missing.
fn color_of(value: f32) -> vec4f {
  let low = plot.colorrange.x;
  let high = plot.colorrange.y;
  if (value < low) { return plot.lowclip; }
  if (value > high) { return plot.highclip; }
  if (!(value >= low && value <= high)) { return plot.nan_color; }
  return colormap_at(u32((value - low) / max(high - low, 1e-20) * f32(arrayLength(&colormap) - 1u) + 0.5));
}
// Whether the color of a value outside of the range, or of a missing one, has no opacity. The colormap is not needed for this.
fn value_shows_nothing(value: f32) -> bool {
  if (value < plot.colorrange.x) { return plot.lowclip.a <= 0; }
  if (value > plot.colorrange.y) { return plot.highclip.a <= 0; }
  return !(value >= plot.colorrange.x && value <= plot.colorrange.y) && plot.nan_color.a <= 0;
}
//#end
// The color of a piece from what `color_at` gives: a color, or a value in the place of its red.
fn final_color(given: vec4f) -> vec4f {
  var color = given;
  //#if VALUES
  if (uses(VALUES)) { color = color_of(given.x); }
  //#end
  return color;
}
fn shows_nothing(given: vec4f) -> bool {
  var nothing = given.a <= 0;
  //#if VALUES
  if (uses(VALUES)) { nothing = value_shows_nothing(given.x); }
  //#end
  return nothing;
}

//#if PICTURE
// The color or the value of the picture at `uv`, from (0, 0) to (1, 1): of the nearest place, or mixed from four.
fn picture_at(uv: vec2f) -> vec4f {
  let size = vec2i(picture_size());
  let p = clamp(uv, vec2f(0), vec2f(1)) * vec2f(size);
  let last = size - 1;
  if (plot.interpolate == 0) {
    let at = clamp(vec2i(p), vec2i(0), last);
    return color_at(u32(at.y * size.x + at.x));
  }
  let low = clamp(vec2i(floor(p - 0.5)), vec2i(0), last);
  let high = min(low + 1, last);
  let f = clamp(p - 0.5 - vec2f(low), vec2f(0), vec2f(1));
  return mix(
    mix(color_at(u32(low.y * size.x + low.x)), color_at(u32(low.y * size.x + high.x)), f.x),
    mix(color_at(u32(high.y * size.x + low.x)), color_at(u32(high.y * size.x + high.x)), f.x),
    f.y,
  );
}
//#end


// Give the pixel a color at a depth from 0 to 1.
fn paint(out: ptr<function, Painted>, color: vec4f, depth: f32) {
  // The color is multiplied by its opacity already.
  (*out).color = vec4f(color.rgb * color.a, color.a);
  //#if SHARP
  (*out).color.a = 254.0 / 255;
  //#end
  //#if TRANSPARENCY
  // What is near counts more in the mean of the colors.
  (*out).color *= clamp(color.a * max(1e-2, 3e3 * pow(1 - clamp(depth_without_layers(depth), 0, 1), 3)), 1e-2, 3e3);
  (*out).hides = vec4f(color.a);
  //#end
}

//#if PAINTED
// The color of a pixel after the painter of the plot: see `paint.jl`. `shown` is the share of the opacity of `color` that the painter doesn't see and that
// stays as it is, such as the soft edge of the piece. `within` goes from -1 to 1 along and across the piece, and `at` is the pixel in the picture.
fn repaint(color: vec4f, shown: f32, at: vec4f, within: vec2f, piece: u32) -> vec4f {
  let share = 2 * (at.xy - scene.corner) / scene.size - 1;
  let next = painted(vec4f(color.rgb, color.a / max(shown, 1e-6)), vec2f(share.x, -share.y), within, piece);
  if (next.a <= 0) { discard; }
  return vec4f(next.rgb, min(next.a, 1) * shown);
}
//#end

//#if EDGES
// Where the edges of a shape cut the pixel's row or column of pixels, for `smooth.wgsl`: `before` is how far the edge lies above or to the left of the pixel's
// center and `after` below or to the right, in pixels. An edge 1.1 pixels away or farther doesn't matter. All in one number from 1/255 to 242/255:
//
//     row or column   edges                     codes   steps
//     0 or 121        both                     1 to 81  9 x 9, of 1/9 pixel
//     0 or 121        only `before`          82 to 100  19 of 1/17 pixel
//     0 or 121        only `after`          101 to 119  19 of 1/17 pixel
//     0 or 121        none                         120
//
// The middle of a step is exactly 0.5, where an edge between two pixels lies.
fn packed_edges(is_flat: bool, before: f32, after: f32) -> f32 {
  let away = max(vec2f(before, after), vec2f(0));
  let is_first = away.x <= away.y;
  let one = u32(min(17 * min(away.x, away.y), 19));
  var code = select(select(101u, 82u, is_first) + one, 120u, one == 19);
  if (max(away.x, away.y) < 1) {
    let both = vec2u(9 * away);
    code = 1 + 9 * both.x + both.y;
  }
  return f32(select(121u, 0u, is_flat) + code) / 255;
}
// The same for a shape between two parallel edges, where `t` is -1 and 1. The others are the changes of `t` to the next pixel. If the shape is thinner than a pixel,
// it can miss the center of the pixel. Then one edge goes through the center, and the other one is as far away as the shape is thick.
fn edges_across(t: f32, t_x: f32, t_y: f32) -> f32 {
  let is_flat = abs(t_y) >= abs(t_x);
  let by = select(t_x, t_y, is_flat);
  let thick = 2 / max(abs(by), 1e-6);
  var low = clamp(0.5 * (1 + t), 0, 1) * thick;
  // The two steps together have to say how thick a thin shape is, or it would look too dark.
  if (thick < 1) { low = (floor(9 * low) + 0.5) / 9; }
  let high = thick - low;
  return packed_edges(is_flat, select(high, low, by > 0), select(low, high, by > 0));
}

// How much of a pixel lies between an edge at this distance and the nearest line between two pixels. At a corner, the pixel can save the edges of only one side, so it
// takes the side for which this is most.
fn shares_beyond(away: vec3f) -> vec3f { return select(vec3f(0), abs(away - 0.5), away < vec3f(1)); }
// The same for a square, where `t` is -1 at the left and the lower side and 1 at the others.
fn edges_of_square(t: vec2f, t_x: vec2f, t_y: vec2f) -> f32 {
  let sizes = max(vec2f(length(vec2f(t_x.x, t_y.x)), length(vec2f(t_x.y, t_y.y))), vec2f(1e-6));
  let share = shares_beyond(vec3f((1 - abs(t)) / sizes, 0));
  return select(edges_across(t.y, t_x.y, t_y.y), edges_across(t.x, t_x.x, t_y.x), share.x > share.y);
}
// The same for a triangle, where `near` says how near the pixel is to each corner, from 0 at the side across to 1. 
fn edges_of_triangle(near: vec3f, near_x: vec3f, near_y: vec3f) -> f32 {
  let share = shares_beyond(near / max(sqrt(near_x * near_x + near_y * near_y), vec3f(1e-6)));
  let k = select(select(2, 1, share.y >= share.z), 0, share.x >= max(share.y, share.z));
  let is_flat = abs(near_y[k]) >= abs(near_x[k]);
  let by = select(near_x, near_y, is_flat);
  let far = near / max(abs(by), vec3f(1e-6));
  let before = select(vec3f(2), far, by > vec3f(0));
  let after = select(vec3f(2), far, by < vec3f(0));
  return packed_edges(is_flat, min(before.x, min(before.y, before.z)), min(after.x, min(after.y, after.z)));
}
// The same for a circle or an ellipse with these radii along x and y. The pixel is at `p`, seen from the center.
fn edges_of_circle(p: vec2f, radii: vec2f) -> f32 {
  let away = p / radii;
  let is_flat = abs(away.y / radii.y) >= abs(away.x / radii.x);
  let row = select(away, away.yx, is_flat);
  let half_row = sqrt(max(1 - row.y * row.y, 0));
  let radius = select(radii.x, radii.y, is_flat);
  return packed_edges(is_flat, (half_row + row.x) * radius, (half_row - row.x) * radius);
}
// The same from the distance to the nearest edge, which grows by `rises` to the next pixel. The other edge is far away.
fn edges_from_distance(inside: f32, rises: vec2f) -> f32 {
  let is_flat = abs(rises.y) >= abs(rises.x);
  let by = select(rises.x, rises.y, is_flat);
  // A distance grows by 1 from pixel to pixel. Near the middle of a small marker, the difference between two pixels is less.
  let far = inside * length(rises) / max(abs(by), 1e-6);
  return packed_edges(is_flat, select(2, far, by > 0), select(far, 2, by > 0));
}
//#end

struct Painted {
  //#if NUMBERS
  // The number of the plot, and that of the piece, counted from 0. The color goes nowhere.
  @location(0) part: vec2u,
  @location(1) color: vec4f,
  //#else
  @location(0) color: vec4f,
  //#if TRANSPARENCY
  // How much of what lies behind is hidden.
  @location(1) hides: vec4f,
  //#end
  //#end
  //#if DEPTH
  @builtin(frag_depth) depth: f32,
  //#end
  //#if ROUND
  //#if SAMPLES
  // Which of the four samples of the pixel get the color.
  @builtin(sample_mask) mask: u32,
  //#end
  //#end
}

//#if EDGES
// Save the edges of a pixel of a mesh. If none is near, the alpha stays as `paint` has set it, so that `smooth.wgsl` can still guess the edges inside of a picture on the mesh.
fn keep_edges(out: ptr<function, Painted>, edges: f32) {
  let code = u32(round(edges * 255));
  if (code != 120 && code != 241) { (*out).color.a = edges; }
}
// A rectangle is two triangles, which follow each other in `faces`. This is the corner of `own`, the one across the side that it shares with `other`, or 3.
//
//     0───3      The triangle 0 1 2 shares the side from 0 to 2 with the triangle 0 2 3, so the corner is 1.
//     │ ╲ │
//     1───2
fn across_shared_side(own: vec3u, other: vec3u) -> u32 {
  let shared = vec3<bool>(any(other == vec3u(own.x)), any(other == vec3u(own.y)), any(other == vec3u(own.z)));
  return select(3u, select(select(2u, 1u, !shared.y), 0u, !shared.x), u32(shared.x) + u32(shared.y) + u32(shared.z) == 2);
}
fn add_edges(out: ptr<function, Painted>, near: vec3f) {
  let near_x = dpdx(near);
  let near_y = dpdy(near);
  // The pixels around one in a triangle thinner than a pixel belong to other triangles, so its sides say nothing about them.
  if (any(near_x * near_x + near_y * near_y > vec3f(1))) { return; }
  keep_edges(out, edges_of_triangle(near, near_x, near_y));
}
//#end

//#if NUMBERS
// The picture of numbers says which piece of which plot is at a pixel, if it covers enough of it to be seen.
fn numbered(piece: u32) -> vec2u { return vec2u(u32(plot.number), piece); }
const FAINT = 0.1;
//#end

