// Triangles between points: a mesh, a surface, a polygon, a band, or the two triangles of an image.

struct Corner {
  @builtin(position) @invariant at: vec4f,
  //#if PICTURE
  @location(0) uv: vec2f,
  //#else
  @location(4) color: vec4f,
  //#end
  //#if WORLD
  @location(1) place: vec3f,
  //#end
  //#if LIT
  @location(3) normal: vec3f,
  //#end
  //#if NUMBERS
  @location(2) @interpolate(flat) point: u32,
  //#end
  //#if EDGES
  // How near the pixel is to each corner, from 0 at the side across to 1.
  @location(5) @interpolate(perspective) near: vec3f,
  //#end
}

// Where the pieces are, for `distances.wgsl`.
//#if TESTS
const PIECE_CORNERS = 3u;
fn piece_count() -> u32 { return arrayLength(&faces) / 3; }
fn piece_corner(piece: u32, corner: u32) -> vec4f {
  var at = to_clip(position_at(faces[3 * piece + corner]));
  at.z = picture_depth(at.z, at.w, plot.depth_shift);
  return at;
}
//#else
// A point of a plot in 2D has NaN for its height.
fn place_at(i: u32) -> vec3f { let p = position_at(i); return vec3f(p.xy, select(0, p.z, p.z == p.z)); }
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
  let start = place_at(own.x);
  let normal = cross(place_at(own.y) - start, place_at(own.z) - start);
  let away = place_at(other[far]) - start;
  return select(3u, k, abs(dot(normal, away)) <= 1e-3 * length(normal) * length(away));
}
//#end
@vertex fn vs(given: Given) -> Corner {
  //#if ORDERED
  let i = faces[3 * drawn(given, given.corner / 3, 0) + given.corner % 3];
  //#else
  //#if EDGES
  let i = faces[given.corner];
  //#else
  let i = given.corner;
  //#end
  //#end
  var out: Corner;
  let p = place_at(i);
  out.at = to_clip(p);
  // The triangles keep the order of drawing among themselves, so all have one layer.
  out.at.z = piece_depth(0, out.at.z, out.at.w, plot.depth_shift);
  //#if PICTURE
  out.uv = (plot.uv_transform * vec4f(uv_at(i), 1, 0)).xy;
  //#else
  out.color = color_at(i);
  //#end
  //#if WORLD
  out.place = (plot.model * vec4f(p, 1)).xyz;
  //#end
  //#if LIT
  out.normal = normal_in_scene(normal_at(i));
  //#end
  //#if NUMBERS
  out.point = i;
  //#end
  //#if EDGES
  // The side between the two triangles of a rectangle is no edge, so each pixel is as far from it as it can be. Direct3D can't write to an entry of `near` by its number.
  out.near = vec3f((vec3u(0, 1, 2) == vec3u(given.corner % 3)) | (vec3u(0, 1, 2) == vec3u(inner_side(given.corner / 3))));
  //#end
  return out;
}

@fragment fn fs(in: Corner) -> Painted {
  var out: Painted;
  //#if CUT
  if (is_cut(in.place)) { discard; }
  //#end
  //#if PICTURE
  if (uses(PICTURE)) { out.color = picture_at(in.uv); }
  //#else
  if (lacks(PICTURE)) { out.color = in.color; }
  //#end
  out.color = final_color(out.color);
  out.color.a *= plot.presence;
  if (out.color.a <= 0) { discard; }
  //#if NUMBERS
  if (out.color.a <= FAINT) { discard; }
  // A piece of a picture is one of its values, and a piece of a mesh is a corner of the triangle.
  out.part = numbered(in.point);
  //#if PICTURE
  let size = vec2i(picture_size());
  let value = clamp(vec2i(in.uv * vec2f(size)), vec2i(0), size - 1);
  out.part = numbered(u32(value.y * size.x + value.x));
  //#end
  //#end
  //#if LIT
  if (uses(LIT)) { out.color = vec4f(lit(out.color.rgb, in.place, in.normal), out.color.a); }
  //#end
  //#if PAINTED
  out.color = repaint(out.color, plot.presence, in.at, vec2f(0), 0);
  //#end
  paint(&out, out.color, in.at.z);
  //#if EDGES
  add_edges(&out, in.near);
  //#end
  return out;
}
//#end
