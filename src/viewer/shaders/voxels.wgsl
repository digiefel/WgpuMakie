// Voxels: small boxes with a color each. `cells` has a number from 0 to 255 for each voxel, four of them in one color of the
// array, and `colormap` the color of each number. Number 0 is empty. The ray goes from voxel to voxel:
//
//     ┌───┬───┬───┐
//     │   │  ─┼▶  │     a side shows where the ray enters or leaves a color, or each side if there is
//     │ ──┼▶  │   │     a gap between the voxels
//     └───┴───┴───┘
//
// With a picture, `colormap` only says which numbers show, and each side of a voxel shows a part of the picture. `sides` says
// which part, with three vectors for each side. `place` is from (0, 0) to (1, 1) on the side:
//
//     place in the picture = vector 0 * place.x + vector 1 * place.y + vector 2
//
// The vectors for number 1 come first: those of its sides -x, -y, -z, +x, +y and +z. Then come those for number 2, and so on.

fn cell_number(cell: vec3i) -> u32 {
  if (any(cell < vec3i(0)) || any(cell >= vec3i(plot.counts))) { return 0; }
  let i = number_of(cell);
  return u32(255 * cells_at(i / 4u)[i % 4u] + 0.5);
}
fn cell_color(cell: vec3i) -> vec4f { return colormap_at(cell_number(cell)); }

//#if PICTURE
// The color of the picture where the ray crosses a side of `cell` at `t`. `axis` points out of the voxel.
fn side_picture(cell: vec3i, ray: Ray, t: f32, axis: vec3f) -> vec4f {
  let at = (ray.start + t * ray.way) * plot.counts - vec3f(cell);
  let outward = axis.x + axis.y + axis.z;
  // Seen from outside, the picture has the same direction on opposite sides.
  let mirrored = select(1 - at, at, outward > 0);
  var place = vec2f(at.x, mirrored.y);
  var side = 2u;
  if (axis.x != 0) { place = vec2f(mirrored.y, at.z); side = 0; }
  else if (axis.y != 0) { place = vec2f(1 - mirrored.x, at.z); side = 1; }
  let gap = clamp(plot.gap, 0, 0.9);
  place = clamp((place - 0.5 * gap) / (1 - gap), vec2f(0), vec2f(1));
  let first = 18 * (cell_number(cell) - 1) + 3 * (side + select(0u, 3u, outward > 0));
  return picture_at(sides_at(first) * place.x + sides_at(first + 1) * place.y + sides_at(first + 2));
}
//#end

// The color of the side of `cell` that the ray crosses at `t`. `axis` points out of the voxel.
fn side_color(cell: vec3i, own_color: vec4f, ray: Ray, t: f32, axis: vec3f) -> vec4f {
  //#if PICTURE
  let color = side_picture(cell, ray, t, axis);
  //#else
  let color = own_color;
  //#end
  //#if LIT
  return vec4f(lit(color.rgb, in_scene(ray.start + t * ray.way), normal_in_scene(axis / (plot.high - plot.low))), color.a);
  //#else
  return color;
  //#end
}
fn axis_of(ts: vec3f, t: f32) -> vec3f {
  if (ts.x == t) { return vec3f(1, 0, 0); }
  if (ts.y == t) { return vec3f(0, 1, 0); }
  return vec3f(0, 0, 1);
}

@fragment fn fs(in: Corner) -> Painted {
  var out: Painted;
  let ray = ray_to(in.place);
  if (ray.near >= ray.far) { discard; }
  // From here on, a voxel is 1 wide.
  let start = ray.start * plot.counts;
  let way = ray.way * plot.counts;
  let forward = vec3i(sign(way));
  var cell = clamp(vec3i(floor(start + ray.near * way)), vec3i(0), vec3i(plot.counts) - 1);
  let gap = clamp(plot.gap, 0, 0.9);
  let has_gap = gap > 0.01;
  var before = vec4f(0);
  var sum = vec3f(0);
  var left = 1.0;
  var first = -1.0;
  var piece = 0u;
  for (var i = 0u; i < u32(plot.counts.x + plot.counts.y + plot.counts.z) + 1u; i++) {
    let color = cell_color(cell);
    let low = vec3f(cell);
    let across = max((low - start) / way, (low + 1 - start) / way);
    let leaves = min(min(across.x, across.y), across.z);
    let next = cell + forward * vec3i(axis_of(across, leaves));
    if (color.a > 0) {
      let half_gap = 0.5 * gap * f32(has_gap);
      let a = (low + half_gap - start) / way;
      let b = (low + 1 - half_gap - start) / way;
      let in_at = max(max(min(a.x, b.x), min(a.y, b.y)), min(a.z, b.z));
      let out_at = min(min(max(a.x, b.x), max(a.y, b.y)), max(a.z, b.z));
      if (in_at < out_at) {
        let solid = color.a >= 0.999;
        // Rounding may put the side of the box a little before `near`.
        let slack = 1e-4 * (ray.far - ray.near);
        let shows_in = in_at >= ray.near - slack && in_at > 0 && in_at <= ray.far && (has_gap || before.a <= 0 || (solid && before.a < 0.999));
        let shows_out = out_at >= ray.near && out_at <= ray.far + slack && (has_gap || cell_color(next).a <= 0);
        if (shows_in) {
          let side = side_color(cell, color, ray, in_at, axis_of(min(a, b), in_at) * -sign(way));
          sum += left * side.a * side.rgb;
          left *= 1 - side.a;
        }
        if (shows_out && left > 0.01) {
          let side = side_color(cell, color, ray, out_at, axis_of(max(a, b), out_at) * sign(way));
          sum += left * side.a * side.rgb;
          left *= 1 - side.a;
        }
        if (first < 0 && (shows_in || shows_out)) {
          first = select(out_at, in_at, shows_in);
          piece = number_of(cell);
        }
      }
    }
    if (left <= 0.001 || leaves >= ray.far) { break; }
    before = color;
    cell = next;
  }
  if (first < 0) { discard; }
  var color = vec4f(sum / max(1 - left, 1e-6), 1 - left);
  //#if PRESENCE
  color.a *= plot.presence;
  //#end
  //#if NUMBERS
  if (color.a <= FAINT) { discard; }
  out.part = numbered(piece);
  //#end
  out.depth = depth_of(ray.start + first * ray.way);
  //#if PAINTED
  //#if PRESENCE
  let shown = max(plot.presence, 1e-6);
  //#else
  let shown = 1f;
  //#end
  color = repaint(color, color.a / shown, in.at, vec2f(0), piece);
  if (color.a <= 0) { discard; }
  //#end
  paint(&out, color, out.depth);
  return out;
}
