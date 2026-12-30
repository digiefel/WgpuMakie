struct Uniforms { clip: mat4x4f, place: mat4x4f, strokecolor: vec4f, view: vec4f, scale: vec3f, alpha: f32, px: f32, strokewidth: f32, cap: u32, segments: u32, time: f32, effect: f32 }
@group(0) @binding(0) var<uniform> u: Uniforms;
@group(0) @binding(1) var<storage, read> positions: array<vec4f>;
@group(0) @binding(2) var<storage, read> colors: array<vec4f>;
fn color_of(i: u32) -> vec4f { return colors[min(i, arrayLength(&colors) - 1u)]; }
fn painted(c: vec4f, alpha: f32) -> vec4f { let a = max(c.a * alpha * u.alpha, -1.0); return vec4f(c.rgb * a, a); }

@group(0) @binding(3) var<storage, read> widths: array<f32>;
struct Out { @builtin(position) at: vec4f, @location(0) color: vec4f, @location(1) @interpolate(flat) half_width: f32,
  // On the screen: the point before the segment, its two points, and the point after it.
  @location(2) @interpolate(flat) start: vec4f, @location(3) @interpolate(flat) end: vec4f, @location(4) @interpolate(flat) joined: vec2u }
fn screen(i: u32) -> vec2f { let p = u.clip * vec4f(positions[i].xyz, 1); return u.view.xy + (p.xy / p.w * vec2f(0.5, -0.5) + 0.5) * u.view.zw; }
// Whether a point is there, or a gap (NaN). The bits tell it, because Metal may compile comparisons as if NaN didn't exist.
fn valid(p: vec4f) -> bool { return all((bitcast<vec3u>(p.xyz) & vec3u(0x7fffffff)) < vec3u(0x7f000000)); }
@vertex fn vs(@builtin(vertex_index) corner: u32, @builtin(instance_index) piece: u32) -> Out {
  var out: Out;
  let i = piece * (1 + u.segments); let last = arrayLength(&positions) - 1;
  if (!(valid(positions[i]) && valid(positions[i + 1]))) { out.at = vec4f(2, 2, 2, 1); return out; }  // outside the picture
  let before = u.segments == 0 && i > 0 && valid(positions[max(i, 1) - 1]);
  let after = u.segments == 0 && i + 1 < last && valid(positions[min(i + 2, last)]);
  let a = screen(i); let b = screen(i + 1);
  out.joined = vec2u(u32(before), u32(after));
  out.start = vec4f(screen(select(i, i - 1, before)), a); out.end = vec4f(b, screen(select(i + 1, i + 2, after)));
  let end = corner >> 1; let at = i + end;
  out.color = color_of(at);
  // A line thinner than 0.8 pixels is drawn that wide, but paler, so a line of width 0 disappears.
  let width = widths[min(at, arrayLength(&widths) - 1)] * u.px;
  out.half_width = 0.5 * max(0.8, width); out.color.a *= min(1, width / 0.8);
  let long = distance(a, b); let dir = select(vec2f(1, 0), (b - a) / long, long > 1e-4);
  let e = f32(end); let side = f32(corner & 1) * 2 - 1;
  let p = mix(a, b, e) + (out.half_width + 1) * (dir * (e * 2 - 1) + vec2f(-dir.y, dir.x) * side);
  out.at = vec4f(((p - u.view.xy) / u.view.zw - 0.5) * vec2f(2, -2), 0.5, 1);
  return out;
}
fn to_segment(p: vec2f, a: vec2f, b: vec2f) -> f32 { let d = b - a; return distance(p, a + d * clamp(dot(p - a, d) / max(dot(d, d), 1e-8), 0, 1)); }
@fragment fn fs(in: Out) -> @location(0) vec4f {
  let p = in.at.xy; let a = in.start.zw; let b = in.end.xy;
  let near = to_segment(p, a, b);
  // Where two joined segments overlap, only the nearer one draws, or their antialiased edges would add up.
  if ((in.joined.x != 0 && to_segment(p, in.start.xy, a) <= near) || (in.joined.y != 0 && to_segment(p, b, in.end.zw) < near)) { discard; }
  var away = near;
  let long = distance(a, b); let dir = select(vec2f(1, 0), (b - a) / long, long > 1e-4);
  let x = dot(p - a, dir); let y = abs(dot(p - a, vec2f(-dir.y, dir.x)));
  let beyond = max(-x, x - long); let round = select(in.joined.x, in.joined.y, x > 0.5 * long) != 0 || u.cap == 2;
  if (!round && beyond > -in.half_width) { away = max(y, beyond + select(in.half_width, 0, u.cap == 1)); }
  return painted(in.color, 1 - smoothstep(-0.7071, 0.7071, away - in.half_width));
}
