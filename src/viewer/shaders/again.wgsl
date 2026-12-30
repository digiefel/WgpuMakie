// Make the whole frame far away again, so that the next group of scenes covers those before it: see `draw_groups!`. The colors stay.

@vertex fn vs(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f {
  return vec4f(f32(i & 1u) * 4 - 1, f32(i >> 1u) * 4 - 1, 1, 1);
}
@fragment fn fs() -> @location(0) vec4f { return vec4f(0); }
