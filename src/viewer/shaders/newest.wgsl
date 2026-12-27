// The end of plots that were drawn from their newest piece on: see "Plots from the newest piece on" in `large.jl`.

//#if FIRST
// Mark each pixel that took no more pieces, with an opacity above 1. The start of a round draws the same triangle, but only for the counters.
@fragment fn fs() -> @location(0) vec4f { return vec4f(0, 0, 0, 2); }
//#else
// Put the plots of a scene onto the frame, at the depth of their layer.
@group(0) @binding(0) var plots: texture_2d<f32>;
@fragment fn fs(@builtin(position) at: vec4f) -> @location(0) vec4f {
  let color = textureLoad(plots, vec2u(at.xy), 0);
  // What would still show through a marked pixel are the segments that it didn't take, and not the background. They look like those above them.
  // If the pixel took only pieces whose own color shows nothing, it stays empty.
  if (color.a > 2.001) { return vec4f(color.rgb / (color.a - 2), 1); }
  return select(color, vec4f(0), color.a >= 2);
}
//#end

// A triangle that covers the picture.
@vertex fn vs(@builtin(vertex_index) i: u32, @builtin(instance_index) layer: u32) -> @builtin(position) vec4f {
  let corner = vec2f(f32(i & 1u) * 4 - 1, f32(i >> 1u) * 4 - 1);
  //#if FIRST
  return vec4f(corner, 0, 1);
  //#else
  return vec4f(corner, bitcast<f32>(0x3f7ffff0u - 4 * layer), 1);
  //#end
}
