// The end of a large line that was drawn from its newest segment on: see "Lines from the newest segment on" in `large.jl`.

//#if FIRST
// Mark each pixel that took no more segments, with an opacity above 1.
@fragment fn fs() -> @location(0) vec4f { return vec4f(0, 0, 0, 2); }
//#else
// Put the line onto the frame, at the place of its scene and at its depth.
struct Placement { corner: vec2f, depth: f32 }
@group(0) @binding(0) var<uniform> placement: Placement;
@group(0) @binding(1) var line: texture_2d<f32>;
@fragment fn fs(@builtin(position) at: vec4f) -> @location(0) vec4f {
  let color = textureLoad(line, vec2u(at.xy - placement.corner), 0);
  // What would still show through a marked pixel are the segments that it didn't take, and not the background. They look like those above them.
  // If the pixel took only segments that have a gap between two dashes there, it stays empty.
  if (color.a > 2.001) { return vec4f(color.rgb / (color.a - 2), 1); }
  return select(color, vec4f(0), color.a >= 2);
}
//#end

// A triangle that covers the picture.
@vertex fn vs(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f {
  let corner = vec2f(f32(i & 1u) * 4 - 1, f32(i >> 1u) * 4 - 1);
  //#if FIRST
  return vec4f(corner, 0, 1);
  //#else
  return vec4f(corner, placement.depth, 1);
  //#end
}
