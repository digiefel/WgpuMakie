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

struct Piece { a: vec2f, c: vec2f, b: vec2f }
@group(0) @binding(4) var<storage, read> letters: array<vec2u>;
@group(0) @binding(5) var<storage, read> pieces: array<Piece>;

// Where a piece that goes one way reaches the height y.
fn x_at(a: vec2f, c: vec2f, b: vec2f, y: f32) -> f32 {
  let k = a.y - 2 * c.y + b.y; let h = c.y - a.y; let r = sqrt(max(h * h - k * (a.y - y), 0));
  let q = h + select(-r, r, b.y > a.y);
  let t = select(clamp((y - a.y) / q, 0, 1), 0, q == 0);
  return mix(mix(a.x, c.x, t), mix(c.x, b.x, t), t);
}
// The integral of clamp(x, 0, 1).
fn area(x: f32) -> f32 { let c = clamp(x, 0, 1); return 0.5 * c * c + max(x - 1, 0); }
// The share of the rectangle with the corner low and the sides size that the pieces from first to last enclose.
fn covered_box(first: u32, last: u32, low: vec2f, size: vec2f) -> f32 {
  var sum = 0.0;
  for (var i = first; i < last; i++) {
    let p = pieces[i]; let a = (p.a - low) / size; let c = (p.c - low) / size; let b = (p.b - low) / size;
    let y0 = clamp(a.y, 0, 1); let y1 = clamp(b.y, 0, 1);
    if (y0 == y1 || min(min(a.x, b.x), c.x) >= 1) { continue; }
    let left = 1 - x_at(a, c, b, y0); let right = 1 - x_at(a, c, b, y1); let d = right - left;
    sum += (y1 - y0) * select((area(right) - area(left)) / d, clamp(0.5 * (left + right), 0, 1), abs(d) < 1e-3);
  }
  return min(abs(sum), 1);
}

fn covered(in: Out) -> f32 {
  let pixel = max(fwidth(in.uv), vec2f(1e-6)); let letter = letters[in.piece]; return covered_box(letter.x, letter.x + letter.y, in.uv - 0.5 * pixel, pixel);
}

@fragment fn fs(in: Out) -> @location(0) vec4f { return painted(in.color, covered(in)); }
