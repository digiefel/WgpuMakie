// What volumes and voxels share. Both are values in a box, and the graphics card follows a ray from the viewer through the box
// for each pixel. Along the ray, `t` is 0 where the viewer is and 1 at the side of the box that this pixel draws:
//
//             ┌───────────┐
//     viewer ─┼───────────┼▶
//     t = 0   │near       │far = 1
//             └───────────┘

struct Corner {
  @builtin(position) at: vec4f,
  //#if VOXELS
  // The edges of voxels lie inside of the box, so a ray for each of the four samples of a pixel makes them smooth.
  @location(0) @interpolate(perspective, sample) place: vec3f,
  //#else
  @location(0) place: vec3f,
  //#end
}

//#if TESTS
// Where the box is, for `distances.wgsl`.
const PIECE_CORNERS = 2u;
fn piece_count() -> u32 { return 1; }
fn piece_corner(piece: u32, corner: u32) -> vec4f {
  var at = to_clip(select(plot.low, plot.high, corner > 0));
  at.z = picture_depth(at.z, at.w, plot.depth_shift);
  return at;
}
//#else
// A strip of triangles around the box. `place` is from 0 to 1 along each side.
@vertex fn vs(@builtin(vertex_index) i: u32) -> Corner {
  var out: Corner;
  out.place = vec3f(f32((0x287au >> i) & 1u), f32((0x02afu >> i) & 1u), f32((0x31e3u >> i) & 1u));
  out.at = to_clip(mix(plot.low, plot.high, out.place));
  out.at.z = picture_depth(out.at.z, out.at.w, plot.depth_shift);
  return out;
}
//#end

struct Ray {
  start: vec3f,
  way: vec3f,
  near: f32,
  far: f32,
}

fn in_scene(p: vec3f) -> vec3f { return (plot.model * vec4f(mix(plot.low, plot.high, p), 1)).xyz; }

// The ray to `place`. If nothing of the box lies along it, `near` is not less than `far`.
fn ray_to(place: vec3f) -> Ray {
  var ray: Ray;
  let seen = to_clip(mix(plot.low, plot.high, place));
  let viewer = scene.from_clip[u32(plot.space)] * vec4f(seen.xy / seen.w, -1, 1);
  let sides = mat3x3f(plot.model[0].xyz, plot.model[1].xyz, plot.model[2].xyz);
  // The rows of the inverse of `sides`, times the determinant.
  let x = cross(sides[1], sides[2]);
  let y = cross(sides[2], sides[0]);
  let z = cross(sides[0], sides[1]);
  let q = viewer.xyz / viewer.w - plot.model[3].xyz;
  let start = vec3f(dot(x, q), dot(y, q), dot(z, q)) / dot(sides[0], x);
  ray.start = (start - plot.low) / (plot.high - plot.low);
  ray.way = place - ray.start;
  ray.way = select(ray.way, vec3f(1e-9), abs(ray.way) < vec3f(1e-9));
  let a = -ray.start / ray.way;
  let b = (1 - ray.start) / ray.way;
  let first = min(a, b);
  let last = max(a, b);
  ray.near = max(max(first.x, first.y), max(first.z, 0));
  ray.far = min(min(last.x, last.y), last.z);
  // Two sides of the box lie at each pixel. The far one draws, because a viewer inside of the box sees only that one.
  if (1 < 0.5 * (ray.near + ray.far)) { ray.far = ray.near; }
  //#if CUT
  let from_here = in_scene(ray.start);
  let to_there = in_scene(ray.start + ray.way);
  for (var k = 0u; k < clip_planes_count(); k++) {
    let here = beyond_plane(from_here, k);
    let there = beyond_plane(to_there, k);
    let crossing = here / (here - there);
    if (here < 0 && there < 0) { ray.far = ray.near; }
    if (here < 0 && there >= 0) { ray.near = max(ray.near, crossing); }
    if (here >= 0 && there < 0) { ray.far = min(ray.far, crossing); }
  }
  //#end
  return ray;
}

// The depth in the picture of a point of the box.
fn depth_of(p: vec3f) -> f32 {
  let clip = to_clip(mix(plot.low, plot.high, p));
  return clamp(picture_depth(clip.z, clip.w, plot.depth_shift) / clip.w, 0, 1);
}

// The place in an array of the value or voxel `cell`.
fn number_of(cell: vec3i) -> u32 {
  let counts = vec3i(plot.counts);
  return u32(cell.x + counts.x * (cell.y + counts.y * cell.z));
}
