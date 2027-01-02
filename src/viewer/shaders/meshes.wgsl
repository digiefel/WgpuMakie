// One mesh at many places, each with its own size, rotation and color.

struct Corner {
  @builtin(position) @invariant at: vec4f,
  //#if PICTURE
  @location(0) uv: vec2f,
  //#end
  @location(1) @interpolate(flat) piece: u32,
  //#if WORLD
  @location(2) place: vec3f,
  //#end
  //#if LIT
  //#if BALL
  //#else
  @location(3) normal: vec3f,
  //#end
  //#end
  //#if BALL
  // The ray of the pixel, with the center of the sphere at 0 and its radius 1: a point near the sphere, and the way into the picture.
  //#if SAMPLES
  @location(4) @interpolate(perspective, sample) start: vec3f,
  //#else
  @location(4) start: vec3f,
  //#end
  //#if SAMPLES
  @location(5) @interpolate(perspective, sample) way: vec3f,
  //#else
  @location(5) way: vec3f,
  //#end
  // The center of the sphere in the scene, and where its points (1, 0, 0), (0, 1, 0) and (0, 0, 1) are from there.
  @location(6) @interpolate(flat) center: vec3f,
  @location(7) @interpolate(flat) x: vec3f,
  @location(8) @interpolate(flat) y: vec3f,
  @location(9) @interpolate(flat) z: vec3f,
  @location(10) @interpolate(flat) color: vec4f,
  //#end
  //#if EDGES
  //#if BALL
  //#else
  @location(4) @interpolate(perspective) near: vec3f,
  //#end
  //#end
  //#if ORDERED
  //#if BALL
  //#else
  // Whether this is the side of the mesh that faces the user.
  @location(8) @interpolate(flat) is_near: u32,
  //#end
  //#end
}

// Where the point `p` of the mesh is at the place `piece`, in the units of the scene.
fn moved_to(piece: u32, p: vec3f) -> vec3f {
  let center = position_at(piece);
  let moved = turn(rotation_at(piece), size_at(piece) * p) * plot.scale;
  if (plot.transform_marker > 0) { return (plot.model * vec4f(center + moved, 1)).xyz; }
  return (plot.model * vec4f(center, 1)).xyz + moved;
}
fn to_picture(place: vec3f) -> vec4f {
  var at = scene.to_clip[u32(plot.space)] * vec4f(place, 1);
  at.z = picture_depth(at.z, at.w, plot.depth_shift);
  return at;
}

//#if TESTS
// Where the pieces are, for `hidden.wgsl`: inside the box around the mesh.
const PIECE_CORNERS = 8u;
fn piece_reach(piece: u32) -> f32 { return 0; }
fn is_out_of_view(piece: u32) -> bool { return false; }
fn piece_count() -> u32 { return position_count(); }
fn piece_corner(piece: u32, corner: u32) -> vec4f {
  if (!is_point(position_at(piece))) { return NOWHERE; }
  let far = vec3<bool>((corner & 1) != 0, (corner & 2) != 0, (corner & 4) != 0);
  return to_picture(moved_to(piece, select(plot.low, plot.high, far)));
}
//#else
//#if BALL
// ## Spheres
//
// Makie's sphere has 1058 triangles, and most spheres of a large plot are only a few pixels wide. So each sphere is drawn as one rectangle, and each of
// its pixels finds the place where the user sees the sphere:
//
//     ┌───────────────┐
//     │    ▄█████▄    │        eye ─────ray of a pixel─────●───────────
//     │   █████████   │                                   ╱ the nearer one of the two
//     │    ▀█████▀    │                                  │  places where the ray meets the sphere
//     └───────────────┘
//
// The sphere can be stretched and turned, so the ray is moved to where the sphere has its center at 0 and the radius 1. If something shows through the
// sphere, the pixel gets the colors of both places.

// How a direction in the mesh lies in the scene.
fn turned_to(piece: u32, v: vec3f) -> vec3f {
  let size = size_at(piece);
  // A sphere without a thickness gets a small one, because nothing can be moved into it.
  let longest = max(max(abs(size.x), abs(size.y)), abs(size.z));
  let thick = select(size, vec3f(1e-3 * longest), abs(size) < vec3f(1e-3 * longest));
  let moved = turn(rotation_at(piece), thick * v) * plot.scale;
  return select(moved, (plot.model * vec4f(moved, 0)).xyz, plot.transform_marker > 0);
}
fn in_scene(at: vec2f, depth: f32) -> vec3f {
  let place = scene.from_clip[u32(plot.space)] * vec4f(at, depth, 1);
  return place.xyz / place.w;
}

@vertex fn vs(given: Given) -> Corner {
  let corner = given.corner;
  let piece = drawn(given, given.instance, position_count());
  var out: Corner;
  out.at = NOWHERE;
  out.piece = piece;
  if (!is_point(position_at(piece)) || shows_nothing(color_at(piece))) { return out; }
  out.color = final_color(color_at(piece));
  let radius = 0.5 * (plot.high - plot.low);
  out.center = moved_to(piece, 0.5 * (plot.low + plot.high));
  out.x = turned_to(piece, vec3f(radius.x, 0, 0));
  out.y = turned_to(piece, vec3f(0, radius.y, 0));
  out.z = turned_to(piece, vec3f(0, 0, radius.z));
  let across = mat3x3f(cross(out.y, out.z), cross(out.z, out.x), cross(out.x, out.y));
  let volume = dot(out.x, across[0]);
  if (volume == 0) { return out; }

  // The rectangle around the sphere in the picture. Its left and right edges are the places `s` where the plane x = s * w touches the sphere, and
  // the same goes for y. If the sphere reaches behind the eye, it can be anywhere.
  let view = scene.to_clip[u32(plot.space)];
  let middle = view * vec4f(out.center, 1);
  let sides = transpose(mat3x4f(view * vec4f(out.x, 0), view * vec4f(out.y, 0), view * vec4f(out.z, 0)));
  let k = middle.w * middle.w - dot(sides[3], sides[3]);
  var low = vec2f(-1);
  var high = vec2f(1);
  if (middle.w > 0 && k > 0) {
    let at = middle.xy / middle.w;
    let a = sides[0] - at.x * sides[3];
    let b = sides[1] - at.y * sides[3];
    let half = -vec2f(dot(a, sides[3]), dot(b, sides[3]));
    let far = sqrt(half * half + k * vec2f(dot(a, a), dot(b, b)));
    let room = 0.1 / scene.size;
    low = max(at + (half - far) / k - room, vec2f(-1));
    high = min(at + (half + far) / k + room, vec2f(1));
    if (any(low >= high)) { return out; }
  } else if (middle.w + length(sides[3]) <= 0) { return out; }
  let place = mix(low, high, vec2f(f32(corner >> 1), f32(corner & 1)));
  out.at = vec4f(place, 0.5, 1);
  out.start = (in_scene(place, clamp(middle.z / max(middle.w, 1e-20), -1, 1)) - out.center) * across / volume;
  out.way = (in_scene(place, 1) - in_scene(place, -1)) * across / volume;
  return out;
}

// Where a ray is nearest to the center of the sphere.
fn nearest_to_center(start: vec3f, way: vec3f) -> vec3f { return start - dot(start, way) / dot(way, way) * way; }
fn is_hit(start: vec3f, way: vec3f) -> bool {
  let nearest = nearest_to_center(start, way);
  return dot(nearest, nearest) < 1;
}

// The color of the sphere at the point `seen` of its surface, which is at `place` in the scene.
fn color_at_place(in: Corner, seen: vec3f, place: vec3f) -> vec3f {
  //#if LIT
  let across = mat3x3f(cross(in.y, in.z), cross(in.z, in.x), cross(in.x, in.y));
  return lit(in.color.rgb, place, across * seen * sign(dot(in.x, across[0])));
  //#else
  return in.color.rgb;
  //#end
}

@fragment fn fs(in: Corner) -> Painted {
  var out: Painted;
  if (!is_hit(in.start, in.way)) { discard; }
  // At the edge, the ray through the middle of the pixel can miss the sphere, and then the pixel shows the place next to it.
  let nearest = nearest_to_center(in.start, in.way);
  let inside = sqrt(max(1 - dot(nearest, nearest), 0)) * normalize(in.way);
  let turn_back = mat3x3f(in.x, in.y, in.z);
  var seen = normalize(nearest - inside);
  var place = in.center + turn_back * seen;
  var at = to_picture(place);
  let is_inside = at.z < 0 || at.w <= 0;
  if (is_inside) {
    // The nearer side lies behind the user, who sees the sphere from inside.
    seen = normalize(nearest + inside);
    place = in.center + turn_back * seen;
    at = to_picture(place);
  }
  if (at.z < 0 || at.z > at.w) { discard; }
  out.depth = at.z / at.w;
  //#if NUMBERS
  out.part = numbered(in.piece);
  //#end
  var color = vec4f(color_at_place(in, seen, place), 1);
  //#if ORDERED
  color.a = in.color.a;
  if (!is_inside) {
    // The nearer side covers the farther one.
    let behind = normalize(nearest + inside);
    let a = color.a;
    color.a = a * (2 - a);
    color = vec4f((color.rgb + (1 - a) * color_at_place(in, behind, in.center + turn_back * behind)) / (2 - a), color.a);
  }
  //#if NUMBERS
  if (color.a <= FAINT) { discard; }
  //#end
  //#end
  paint(&out, color, out.depth);
  //#if EDGES
  // How far the ray passes from the center of the sphere, which is 1 at the edge.
  let far = length(nearest);
  let rises = -vec2f(dpdx(far), dpdy(far));
  keep_edges(&out, edges_from_distance((1 - far) / max(length(rises), 1e-6), rises));
  //#end
  return out;
}
//#else
//#if EDGES
// The corner across the side that the triangle shares with the next one in the same plane, or 3: see `across_shared_side`.
fn inner_side(triangle: u32) -> u32 {
  let own = vec3u(faces[3 * triangle], faces[3 * triangle + 1], faces[3 * triangle + 2]);
  let next = 3 * (triangle ^ 1);
  if (next >= arrayLength(&faces)) { return 3; }
  let other = vec3u(faces[next], faces[next + 1], faces[next + 2]);
  let k = across_shared_side(own, other);
  if (k == 3) { return 3; }
  let far = across_shared_side(other, own);
  let start = corner_at(own.x);
  let normal = cross(corner_at(own.y) - start, corner_at(own.z) - start);
  let away = corner_at(other[far]) - start;
  return select(3u, k, abs(dot(normal, away)) <= 1e-3 * length(normal) * length(away));
}
//#end
@vertex fn vs(given: Given) -> Corner {
  //#if EDGES
  let i = faces[given.corner];
  //#else
  let i = given.corner;
  //#end
  //#if ORDERED
  let piece = drawn(given, given.instance / 2, position_count());
  //#else
  let piece = drawn(given, given.instance, position_count());
  //#end
  var out: Corner;
  out.at = NOWHERE;
  out.piece = piece;
  if (!is_point(position_at(piece))) { return out; }
  //#if PICTURE
  //#else
  if (lacks(PICTURE) && shows_nothing(color_at(piece))) { return out; }
  //#end
  //#if ORDERED
  // The far side of a mesh comes first. A mesh that is mirrored has its corners in the opposite order.
  let sides = size_at(piece) * plot.scale;
  let is_mirrored = sides.x * sides.y * sides.z < 0;
  out.is_near = select(given.instance % 2, 1 - given.instance % 2, is_mirrored);
  //#if UNDER
  // The near side comes first.
  out.is_near = 1 - out.is_near;
  //#end
  //#end
  let place = moved_to(piece, corner_at(i));
  out.at = to_picture(place);
  //#if PICTURE
  out.uv = (plot.uv_transform * vec4f(uv_at(i), 1, 0)).xy;
  //#end
  //#if WORLD
  out.place = place;
  //#end
  //#if LIT
  // A mesh that is stretched along one side turns its normals away from that side.
  let size = size_at(piece);
  let normal = turn(rotation_at(piece), normal_at(i) / select(vec3f(1e-6), size, abs(size) > vec3f(1e-6))) / plot.scale;
  out.normal = select(normal, normal_in_scene(normal), plot.transform_marker > 0);
  //#end
  //#if EDGES
  // The side between the two triangles of a rectangle is no edge, so each pixel is as far from it as it can be. Direct3D can't write to an entry of `near` by its number.
  out.near = vec3f((vec3u(0, 1, 2) == vec3u(given.corner % 3)) | (vec3u(0, 1, 2) == vec3u(inner_side(given.corner / 3))));
  //#end
  return out;
}

//#if ORDERED
@fragment fn fs(in: Corner, @builtin(front_facing) is_front: bool) -> Painted {
  if (is_front != (in.is_near == 1)) { discard; }
//#else
@fragment fn fs(in: Corner) -> Painted {
//#end
  var out: Painted;
  //#if CUT
  if (is_cut(in.place)) { discard; }
  //#end
  var color: vec4f;
  //#if PICTURE
  if (uses(PICTURE)) { color = picture_at(in.uv); }
  //#else
  if (lacks(PICTURE)) { color = color_at(in.piece); }
  //#end
  color = final_color(color);
  color.a *= presence_at(in.piece);
  // The vertices leave out a mesh without a color. A shader that can discard a pixel makes the graphics card compute the colors of all
  // the meshes behind each other there, so an opaque plot does without.
  //#if PICTURE
  if (color.a <= 0) { discard; }
  //#else
  if (!COVERS && color.a <= 0) { discard; }
  //#end
  //#if NUMBERS
  if (color.a <= FAINT) { discard; }
  out.part = numbered(in.piece);
  //#end
  //#if LIT
  if (uses(LIT)) { color = vec4f(lit(color.rgb, in.place, in.normal), color.a); }
  //#end
  //#if PAINTED
  color = repaint(color, presence_at(in.piece), in.at, vec2f(0), in.piece);
  //#end
  paint(&out, color, in.at.z);
  //#if EDGES
  add_edges(&out, in.near);
  //#end
  return out;
}
//#end
//#end
