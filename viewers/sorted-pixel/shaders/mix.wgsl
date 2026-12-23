// The values of an array between two figures: `moment` is 0 for those of the first and 1 for those of the second.
//
//     first array   ●────●────●────●         4 values
//     between       ●──●──●──●──●──●──●      as many as the longer one has
//     second array  ●──●──●──●──●──●──●      7 values
//
// The shorter array gives the values that lie as far along it, so that a line with few points becomes one with many.

struct Mix {
  // For points, from the units of each figure to the picture. The result is then a place in the picture.
  first_to_picture: mat4x4f,
  second_to_picture: mat4x4f,
  moment: f32,
  first_count: u32,
  second_count: u32,
  count: u32,
  first_width: u32,
  second_width: u32,
  width: u32,
}
@group(0) @binding(0) var<uniform> plot: Mix;
@group(0) @binding(1) var<storage, read> first: array<u32>;
@group(0) @binding(2) var<storage, read> second: array<u32>;
@group(0) @binding(3) var<storage, read_write> between: array<u32>;

// The two values next to the place of value `i` in an array of `count` values, and how far it lies from the lower one.
struct Place { low: u32, high: u32, share: f32 }
fn place_in(count: u32, i: u32) -> Place {
  if (count == plot.count) { return Place(i, i, 0); }
  let at = f32(i) * f32(count - 1) / f32(plot.count - 1);
  let low = min(u32(at), count - 1);
  return Place(low, min(low + 1, count - 1), at - f32(low));
}
// Where nothing has to be mixed, a missing value next to it does no harm.
fn mixed(a: vec4f, b: vec4f, share: f32) -> vec4f {
  if (share <= 0) { return a; }
  return mix(a, b, share);
}

//#if COLORS
fn first_at(i: u32) -> vec4f { return unpack4x8unorm(first[i]); }
fn second_at(i: u32) -> vec4f { return unpack4x8unorm(second[i]); }
//#else
// Number `k` of value `i`. The shader compiler of Windows fails on a loop over the parts of a vector.
fn first_number(i: u32, k: u32) -> f32 {
  if (k >= plot.first_width) { return 0; }
  return bitcast<f32>(first[plot.first_width * i + k]);
}
fn first_at(i: u32) -> vec4f { return vec4f(first_number(i, 0), first_number(i, 1), first_number(i, 2), first_number(i, 3)); }
fn second_number(i: u32, k: u32) -> f32 {
  if (k >= plot.second_width) { return 0; }
  return bitcast<f32>(second[plot.second_width * i + k]);
}
fn second_at(i: u32) -> vec4f { return vec4f(second_number(i, 0), second_number(i, 1), second_number(i, 2), second_number(i, 3)); }
//#end

@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) id: vec3u) {
  let i = id.x;
  if (i >= plot.count) { return; }
  let a = place_in(plot.first_count, i);
  let b = place_in(plot.second_count, i);
  var from_value = mixed(first_at(a.low), first_at(a.high), a.share);
  var to_value = mixed(second_at(b.low), second_at(b.high), b.share);
  //#if POINTS
  from_value = plot.first_to_picture * vec4f(from_value.xyz, 1);
  to_value = plot.second_to_picture * vec4f(to_value.xyz, 1);
  //#end
  let value = mix(from_value, to_value, plot.moment);
  //#if COLORS
  between[i] = pack4x8unorm(value);
  //#else
  let at = plot.width * i;
  between[at] = bitcast<u32>(value.x);
  if (plot.width > 1) { between[at + 1] = bitcast<u32>(value.y); }
  if (plot.width > 2) { between[at + 2] = bitcast<u32>(value.z); }
  if (plot.width > 3) { between[at + 3] = bitcast<u32>(value.w); }
  //#end
}
