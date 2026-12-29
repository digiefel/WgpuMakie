// Put the sum of the transparent plots onto the picture: see `draw_transparent!`.

//#if SAMPLES
@group(0) @binding(0) var colors: texture_multisampled_2d<f32>;
@group(0) @binding(1) var through: texture_multisampled_2d<f32>;
//#else
@group(0) @binding(0) var colors: texture_2d<f32>;
@group(0) @binding(1) var through: texture_2d<f32>;
//#end

// A triangle that covers the picture.
@vertex fn vs(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f {
  return vec4f(f32(i & 1u) * 4 - 1, f32(i >> 1u) * 4 - 1, 0, 1);
}

//#if SAMPLES
@fragment fn fs(@builtin(position) at: vec4f, @builtin(sample_index) number: u32) -> @location(0) vec4f {
//#else
@fragment fn fs(@builtin(position) at: vec4f) -> @location(0) vec4f {
  const number = 0;
//#end
  let sum = textureLoad(colors, vec2u(at.xy), number);
  let covers = 1 - textureLoad(through, vec2u(at.xy), number).x;
  if (covers <= 0) { discard; }
  return vec4f(sum.rgb / max(sum.a, 1e-5) * covers, covers);
}
