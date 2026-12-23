struct Uniforms { clip: mat4x4f, place: mat4x4f, strokecolor: vec4f, view: vec4f, scale: vec3f, alpha: f32, px: f32, strokewidth: f32, cap: u32, segments: u32, time: f32, effect: f32 }
@group(0) @binding(0) var<uniform> u: Uniforms;
@group(0) @binding(1) var<storage, read> positions: array<vec4f>;
@group(0) @binding(2) var<storage, read> colors: array<vec4f>;
fn color_of(i: u32) -> vec4f { return colors[min(i, arrayLength(&colors) - 1u)]; }
fn painted(c: vec4f, alpha: f32) -> vec4f { let a = max(c.a * alpha * u.alpha, -1.0); return vec4f(c.rgb * a, a); }

struct Out { @builtin(position) at: vec4f, @location(0) color: vec4f }
@vertex fn vs(@builtin(vertex_index) i: u32) -> Out { let p = u.clip * vec4f(positions[i].xyz, 1); return Out(vec4f(p.xy, 0.5 * p.w, p.w), color_of(i)); }
@fragment fn fs(in: Out) -> @location(0) vec4f { return painted(in.color, 1); }
