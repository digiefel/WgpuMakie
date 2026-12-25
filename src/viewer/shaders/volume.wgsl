// A volume: values or colors in a box. `boxes.wgsl` finds the ray, and `march` follows it in `samples` steps of equal length.

// The value at `p`, mixed from the eight around it, or the nearest one.
fn value_at(p: vec3f) -> vec4f {
  let last = vec3i(plot.counts) - 1;
  let at = clamp(p, vec3f(0), vec3f(1)) * plot.counts;
  if (plot.interpolate == 0) { return color_at(number_of(min(vec3i(at), last))); }
  let low = clamp(vec3i(floor(at - 0.5)), vec3i(0), last);
  let high = min(low + 1, last);
  let f = clamp(at - 0.5 - vec3f(low), vec3f(0), vec3f(1));
  return mix(
    mix(
      mix(color_at(number_of(low)), color_at(number_of(vec3i(high.x, low.yz))), f.x),
      mix(color_at(number_of(vec3i(low.x, high.y, low.z))), color_at(number_of(vec3i(high.xy, low.z))), f.x), f.y),
    mix(
      mix(color_at(number_of(vec3i(low.xy, high.z))), color_at(number_of(vec3i(high.x, low.y, high.z))), f.x),
      mix(color_at(number_of(vec3i(low.x, high.yz))), color_at(number_of(high)), f.x), f.y),
    f.z);
}

//#if LIT
// The direction in which the values fall fastest.
fn downhill(p: vec3f) -> vec3f {
  let x = vec3f(0.5 / plot.counts.x, 0, 0);
  let y = vec3f(0, 0.5 / plot.counts.y, 0);
  let z = vec3f(0, 0, 0.5 / plot.counts.z);
  let fall = vec3f(value_at(p - x).x - value_at(p + x).x, value_at(p - y).x - value_at(p + y).x, value_at(p - z).x - value_at(p + z).x);
  return normal_in_scene(fall * plot.counts / (plot.high - plot.low));
}
//#end

// The color of the volume along the ray, and at which `t` it begins.
struct Seen {
  color: vec4f,
  t: f32,
}

fn march(ray: Ray) -> Seen {
  let count = u32(max(plot.samples, 1));
  let step = (ray.far - ray.near) / f32(count);
  // How much a step adds is per side of the box.
  let thickness = step * length(ray.way) * plot.absorption;

  //#if SURFACE
  // The first place whose value is near `isovalue`.
  for (var i = 0u; i < count; i++) {
    let t = ray.near + (f32(i) + 0.5) * step;
    let p = ray.start + t * ray.way;
    if (abs(value_at(p).x - plot.isovalue) < plot.isorange) {
      let color = final_color(vec4f(plot.isovalue));
      //#if LIT
      return Seen(vec4f(lit(color.rgb, in_scene(p), downhill(p)), color.a), t);
      //#else
      return Seen(color, t);
      //#end
    }
  }
  return Seen(vec4f(0), ray.near);
  //#end

  //#if SHELLS
  // Surfaces at several values, one inside the other. Only near those values does the colormap have a color. A step into such a
  // surface hides as much as its color says, however long the step is.
  var sum = vec3f(0);
  var left = 1.0;
  var first = -1.0;
  for (var i = 0u; i < count; i++) {
    let t = ray.near + (f32(i) + 0.5) * step;
    let p = ray.start + t * ray.way;
    let color = final_color(value_at(p));
    if (color.a <= 0) { continue; }
    if (first < 0) { first = t; }
    //#if LIT
    sum += left * color.a * lit(color.rgb, in_scene(p), downhill(p));
    //#else
    sum += left * color.a * color.rgb;
    //#end
    left *= 1 - color.a;
    if (left <= 0.01) { break; }
  }
  return Seen(vec4f(sum / max(1 - left, 1e-6), 1 - left), max(first, ray.near));
  //#end

  //#if HIGHEST
  // The highest value. One above the colors counts only if there is a color for it.
  var highest = -1e38;
  var some = false;
  for (var i = 0u; i < count; i++) {
    let value = value_at(ray.start + (ray.near + (f32(i) + 0.5) * step) * ray.way).x;
    some = some || value == value;
    if (value > highest && (value <= plot.colorrange.y || plot.highclip.a > 0)) { highest = value; }
  }
  if (!some) { return Seen(plot.nan_color, ray.near); }
  return Seen(final_color(vec4f(select(highest, 1e38, highest == -1e38))), ray.near);
  //#end

  //#if SUMS
  // Colors that shine through each other.
  var sum = vec4f(0);
  for (var i = 0u; i < count; i++) {
    let color = value_at(ray.start + (ray.near + (f32(i) + 0.5) * step) * ray.way);
    sum = 1 - (1 - sum) * (1 - clamp(thickness * color, vec4f(0), vec4f(1)));
  }
  return Seen(sum, ray.near);
  //#end

  //#if SMOKE
  // Each step hides a part of what lies behind it.
  var sum = vec3f(0);
  var left = 1.0;
  for (var i = 0u; i < count; i++) {
    let value = value_at(ray.start + (ray.near + (f32(i) + 0.5) * step) * ray.way);
    //#if INDEXED
    let color = colormap_at(u32(clamp(value.x - 1, 0, f32(arrayLength(&colormap) - 1u))));
    //#else
    let color = final_color(value);
    //#end
    let share = clamp(thickness * color.a, 0, 1);
    sum += left * share * color.rgb;
    left *= 1 - share;
    if (left <= 0.01) { break; }
  }
  return Seen(vec4f(sum / max(1 - left, 1e-6), 1 - left), ray.near);
  //#end
}

@fragment fn fs(in: Corner) -> Painted {
  var out: Painted;
  let ray = ray_to(in.place);
  if (ray.near >= ray.far) { discard; }
  let seen = march(ray);
  var color = seen.color;
  //#if PRESENCE
  color.a *= plot.presence;
  //#end
  if (!(color.a > 0.001)) { discard; }
  //#if NUMBERS
  if (color.a <= FAINT) { discard; }
  out.part = numbered(0);
  //#end
  out.depth = depth_of(ray.start + seen.t * ray.way);
  //#if PAINTED
  //#if PRESENCE
  let shown = max(plot.presence, 1e-6);
  //#else
  let shown = 1f;
  //#end
  color = repaint(color, color.a / shown, in.at, vec2f(0), 0);
  if (color.a <= 0) { discard; }
  //#end
  paint(&out, color, out.depth);
  return out;
}
