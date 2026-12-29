// The beginning and the end of plots that were drawn from their newest or their nearest piece on: see "Plots from the newest piece on" in `large.jl`, and
// "From the nearest piece on" in `order.jl`.

//#if FIRST
// Mark each pixel that took no more pieces, with an opacity above 1. The same triangle empties a scene that is drawn again.
@fragment fn fs() -> @location(0) vec4f { return vec4f(0, 0, 0, 2); }
//#else
//#if SECOND
// Take over the depths of the frame.
//#if SAMPLES
@group(0) @binding(0) var depths: texture_depth_multisampled_2d;
//#else
@group(0) @binding(0) var depths: texture_depth_2d;
//#end
struct Taken { @location(0) color: vec4f, @builtin(frag_depth) depth: f32 }
@fragment fn fs(@builtin(position) at: vec4f) -> Taken {
  return Taken(vec4f(0), textureLoad(depths, vec2u(at.xy), 0));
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
// Put the plots onto the frame: all pixels, only the see-through ones (`PRESENCE`), or only the opaque ones (`HARD`).
@fragment fn fs(@builtin(position) at: vec4f) -> @location(0) vec4f {
  let color = color_of_pixel(vec2u(at.xy));
  if (color.a <= 0) { discard; }
  //#if PRESENCE
  if (color.a == 1) { discard; }
  //#end
  //#if HARD
  if (color.a < 1) { discard; }
  //#end
  return color;
}
//#end
//#end

// A triangle that covers the picture.
struct Triangle {
  @builtin(position) at: vec4f,
}
@vertex fn vs(@builtin(vertex_index) i: u32, @builtin(instance_index) number: u32) -> Triangle {
  let corner = vec2f(f32(i & 1u) * 4 - 1, f32(i >> 1u) * 4 - 1);
  var out: Triangle;
  out.at = vec4f(corner, 0, 1);
  //#if THIRD
  //#else
  //#if FIRST
  //#else
  // The plots of a scene go at the depth of their layer.
  out.at.z = bitcast<f32>(0x3f7ffff0u - 4 * number);
  //#end
  //#end
  return out;
}
