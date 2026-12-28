// The beginning and the end of plots that were drawn from their newest or their nearest piece on: see "Plots from the newest piece on" in `large.jl`, and
// "From the nearest piece on" in `order.jl`.

//#if FIRST
// Mark each pixel that took no more pieces, with an opacity above 1. The same triangle empties a scene that is drawn again.
@fragment fn fs() -> @location(0) vec4f { return vec4f(0, 0, 0, 2); }
//#else
//#if SECOND
// Take over the depths of the frame. Where something ends in the middle of a pixel, the farthest of the four depths counts.
@group(0) @binding(0) var depths: texture_depth_multisampled_2d;
struct Taken { @location(0) color: vec4f, @builtin(frag_depth) depth: f32 }
@fragment fn fs(@builtin(position) at: vec4f) -> Taken {
  let place = vec2u(at.xy);
  return Taken(vec4f(0), max(max(textureLoad(depths, place, 0), textureLoad(depths, place, 1)), max(textureLoad(depths, place, 2), textureLoad(depths, place, 3))));
}
//#else
@group(0) @binding(0) var plots: texture_2d<f32>;
fn color_of_pixel(place: vec2u) -> vec4f {
  let color = textureLoad(plots, place, 0);
  // What would still show through a marked pixel are the pieces that it didn't take, and not the background. They look like those above them.
  // If the pixel took only pieces whose own color shows nothing, it stays empty.
  if (color.a > 2.001) { return vec4f(color.rgb / (color.a - 2), 1); }
  return select(color, vec4f(0), color.a >= 2);
}
//#if THIRD
// Put the plots onto the frame, twice. The first time, each pixel gets its own color. But if something nearer covers only some of the four places in the
// pixel, those are left out. The second time they get the color of the pixel next to this one that is as near as they are, because there the plots
// ended at the same depth.
@group(0) @binding(1) var depths: texture_depth_multisampled_2d;
struct Shown { @location(0) color: vec4f, @builtin(sample_mask) samples: u32 }
fn depths_at(place: vec2i) -> vec4f {
  return vec4f(textureLoad(depths, place, 0), textureLoad(depths, place, 1), textureLoad(depths, place, 2), textureLoad(depths, place, 3));
}
fn largest(a: vec4f) -> f32 { return max(max(a.x, a.y), max(a.z, a.w)); }
@fragment fn fs(@builtin(position) at: vec4f, @location(0) @interpolate(flat) round: u32) -> Shown {
  let place = vec2i(at.xy);
  let own = depths_at(place);
  let far = largest(own);
  let near = -largest(-own);
  // The depths of a flat piece differ a little too. 1 - depth is about 1 / distance.
  let is_edge = far - near > 0.02 * (1 - near);
  let is_nearer = own < vec4f(select(-1.0, 0.5 * (near + far), is_edge));
  let samples = select(vec4u(0), vec4u(1, 2, 4, 8), is_nearer == vec4<bool>(round == 1));
  if (round == 0) { return Shown(color_of_pixel(vec2u(place)), samples.x | samples.y | samples.z | samples.w); }
  if (!is_edge) { discard; }
  var best = place;
  var least = far - near;
  let size = vec2i(textureDimensions(depths));
  for (var k = 0; k < 9; k++) {
    let other = clamp(place + vec2i(k % 3 - 1, k / 3 - 1), vec2i(0), size - 1);
    let away = abs(largest(depths_at(other)) - near);
    if (away < least) {
      least = away;
      best = other;
    }
  }
  return Shown(color_of_pixel(vec2u(best)), samples.x | samples.y | samples.z | samples.w);
}
//#else
// Put the plots of a scene onto the frame, at the depth of their layer.
@fragment fn fs(@builtin(position) at: vec4f) -> @location(0) vec4f { return color_of_pixel(vec2u(at.xy)); }
//#end
//#end
//#end

// A triangle that covers the picture.
struct Triangle {
  @builtin(position) at: vec4f,
  //#if THIRD
  @location(0) @interpolate(flat) round: u32,
  //#end
}
@vertex fn vs(@builtin(vertex_index) i: u32, @builtin(instance_index) number: u32) -> Triangle {
  let corner = vec2f(f32(i & 1u) * 4 - 1, f32(i >> 1u) * 4 - 1);
  var out: Triangle;
  out.at = vec4f(corner, 0, 1);
  //#if THIRD
  out.round = number;
  //#else
  //#if FIRST
  //#else
  // The number of the layer.
  out.at.z = bitcast<f32>(0x3f7ffff0u - 4 * number);
  //#end
  //#end
  return out;
}
