// How lights fall on a surface, as in Makie's other backends: the Blinn-Phong model, with an edge between light and shadow
// that is a little soft.

//#if LIT
// Makes a value from -1 to 1 positive without a corner at 0.
fn soften(x: f32) -> f32 {
  let p = x + 1.4355868731;
  let p2 = p * p;
  let p4 = p2 * p2;
  return select(x, 0.00390625 * p4 * p4, x < 0.20508383900190955);
}

// The light that goes `along` a direction to the surface, and back to the viewer. `view` is the direction from the viewer to
// the surface.
fn reflected(light: vec3f, along: vec3f, view: vec3f, normal: vec3f, color: vec3f) -> vec3f {
  let facing = dot(along, normal);
  let spread = soften(-facing) + plot.backlight * soften(facing);
  let middle = normalize(along + view);
  let shine = pow(max(dot(middle, -normal), 0), plot.shininess) + plot.backlight * pow(max(dot(middle, normal), 0), plot.shininess);
  return light * (plot.diffuse * spread * color + plot.specular * select(0, shine, spread > 0));
}

// The color of a surface at the point `p` of the scene.
fn lit(color: vec3f, p: vec3f, normal_there: vec3f) -> vec3f {
  let size = length(normal_there);
  if (!(size > 1e-20)) { return color; }
  let normal = normal_there / size;
  // The viewer looks along the line from the nearest point that this pixel can show.
  let seen = scene.to_clip[u32(plot.space)] * vec4f(p, 1);
  let near = scene.from_clip[u32(plot.space)] * vec4f(seen.xy / seen.w, -1, 1);
  let view = normalize(p - near.xyz / near.w);
  var sum = scene.ambient.rgb * color;
  for (var i = 0u; i < u32(scene.light_count); i++) {
    let light = scene.lights[i];
    let kind = light.color_and_kind.w;
    let place = light.place_and_first.xyz;
    let direction = light.direction_and_second.xyz;
    let first = light.place_and_first.w;
    let second = light.direction_and_second.w;
    var along = direction;
    var share = 1.0;
    if (kind == POINT) {
      let way = p - place;
      let far = length(way);
      along = way / max(far, 1e-20);
      share = 1 / (1 + first * far + second * far * far);
    } else if (kind == SPOT) {
      along = normalize(p - place);
      share = smoothstep(second, first, dot(along, direction));
    } else if (kind == RECTANGLE) {
      let there = p + dot(place - p, along) * along - place;
      let x = abs(dot(there, light.side.xyz) / dot(light.side.xyz, light.side.xyz));
      let y = abs(dot(there, light.other_side.xyz) / dot(light.other_side.xyz, light.other_side.xyz));
      share = smoothstep(0.45, 0.55, 1 - x) * smoothstep(0.45, 0.55, 1 - y);
    }
    sum += share * reflected(light.color_and_kind.rgb, along, view, normal, color);
  }
  return sum;
}
const POINT = 1.0;
const SPOT = 2.0;
const RECTANGLE = 3.0;
//#end
