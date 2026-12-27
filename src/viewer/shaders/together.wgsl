// Put the sum of the transparent plots onto the picture: see `draw_transparent!`.

@group(0) @binding(0) var colors: texture_multisampled_2d<f32>;
@group(0) @binding(1) var through: texture_multisampled_2d<f32>;

// A triangle that covers the picture.
@vertex fn vs(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f {
  return vec4f(f32(i & 1u) * 4 - 1, f32(i >> 1u) * 4 - 1, 0, 1);
}

@fragment fn fs(@builtin(position) at: vec4f, @builtin(sample_index) sample: u32) -> @location(0) vec4f {
  let sum = textureLoad(colors, vec2u(at.xy), sample);
  let covers = 1 - textureLoad(through, vec2u(at.xy), sample).x;
  if (covers <= 0) { discard; }
  return vec4f(sum.rgb / max(sum.a, 1e-5) * covers, covers);
}
