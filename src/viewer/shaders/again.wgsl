// Make the whole frame far away again, so that the next group of scenes covers those before it: see `draw_groups!`. The colors stay.
// `FIRST` is the background of a frame that is drawn from its newest piece on. Its color is the number of the triangle, with 8 bits for red, green and blue.

struct Triangle { @builtin(position) at: vec4f, @location(0) @interpolate(flat) color: vec4f }
@vertex fn vs(@builtin(vertex_index) i: u32, @builtin(instance_index) number: u32) -> Triangle {
  return Triangle(vec4f(f32(i & 1u) * 4 - 1, f32(i >> 1u) * 4 - 1, 1, 1), unpack4x8unorm(number | 0xff000000));
}
@fragment fn fs(in: Triangle) -> @location(0) vec4f {
  //#if FIRST
  return in.color;
  //#else
  return vec4f(0);
  //#end
}
