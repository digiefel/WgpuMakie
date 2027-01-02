struct Uniforms { clip: mat4x4f, place: mat4x4f, strokecolor: vec4f, view: vec4f, scale: vec3f, alpha: f32, px: f32, strokewidth: f32, cap: u32, segments: u32, time: f32, effect: f32 }
@group(0) @binding(0) var<uniform> u: Uniforms;
@group(0) @binding(1) var<storage, read> positions: array<vec4f>;
@group(0) @binding(2) var<storage, read> colors: array<vec4f>;
fn color_of(i: u32) -> vec4f { return colors[min(i, arrayLength(&colors) - 1u)]; }
fn painted(c: vec4f, alpha: f32) -> vec4f { let a = max(c.a * alpha * u.alpha, -1.0); return vec4f(c.rgb * a, a); }

struct Box { size: vec2f, corner: vec2f, offset: vec3f, _pad: f32, rotation: vec4f }
@group(0) @binding(3) var<storage, read> boxes: array<Box>;
struct Out { @builtin(position) at: vec4f, @location(0) uv: vec2f, @location(1) @interpolate(flat) color: vec4f, @location(2) @interpolate(flat) piece: u32, @location(3) @interpolate(flat) pixels: vec2f }
fn turn(q: vec4f, v: vec3f) -> vec3f { return v + 2 * cross(q.xyz, cross(q.xyz, v) + q.w * v); }
@vertex fn vs(@builtin(vertex_index) corner: u32, @builtin(instance_index) i: u32) -> Out {
  var out: Out;
  let box = boxes[min(i, arrayLength(&boxes) - 1)];
  let p = u.place * vec4f(positions[i].xyz, 1); let size = u.scale.xy * box.size;
  let centre = u.clip * vec4f(p.xyz / p.w + u.scale * box.offset, 1);
  let right = u.clip * vec4f(turn(box.rotation, vec3f(1, 0, 0)), 0); let up = u.clip * vec4f(turn(box.rotation, vec3f(0, 1, 0)), 0);
  // The size of the square in pixels.
  out.pixels = abs(size) * vec2f(length(right.xy * u.view.zw), length(up.xy * u.view.zw)) * 0.5 / centre.w;
  let room = (1 + max(u.strokewidth, 0) * u.px) / max(out.pixels, vec2f(1e-3));
  out.uv = select(-room, 1 + room, vec2<bool>((corner >> 1) != 0, (corner & 1) != 0));
  let at = u.scale.xy * box.corner + size * vec2f(out.uv.x, 1 - out.uv.y);
  let c = centre + right * at.x + up * at.y;
  out.at = vec4f(c.xy, 0.5 * c.w, c.w); out.color = color_of(i); out.piece = i;
  return out;
}

fn inside(p: vec2f, size: vec2f) -> f32 { return 0.5 * min(size.x, size.y) - length(p); }
fn covered(d: f32) -> f32 { return smoothstep(-0.7071, 0.7071, d); }
@fragment fn fs(in: Out) -> @location(0) vec4f {
  let d = inside((in.uv - 0.5) * in.pixels, in.pixels); let w = u.strokewidth * u.px;
  let outer = covered(d + max(w, 0)); let inner = select(outer, covered(d + min(w, 0)), w != 0);
  return painted(in.color, inner) + painted(u.strokecolor, outer - inner);
}
