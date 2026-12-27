// Where nothing shows through the pieces before it any more: see "Where to stop" in `order.jl`.

//#if FIRST
// A triangle over the whole frame, at the largest depth.
@vertex fn vs(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f {
  return vec4f(f32(i & 1u) * 4 - 1, f32(i >> 1u) * 4 - 1, 1, 1);
}
//#else
@vertex fn vs(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f {
  return vec4f(f32(i & 1u) * 4 - 1, f32(i >> 1u) * 4 - 1, 0, 1);
}

// Give each pixel of the frame that depth, and leave its color.
@group(0) @binding(0) var covered: texture_depth_2d;
struct Covered { @location(0) color: vec4f, @builtin(frag_depth) depth: f32 }
@fragment fn fs(@builtin(position) at: vec4f) -> Covered {
  let depth = textureLoad(covered, vec2u(at.xy), 0);
  if (depth >= 1) { discard; }
  // `covered` has less exact depths than the frame, and its last piece has to be drawn too.
  return Covered(vec4f(0), depth + 3e-7);
}
//#end
