// One mesh at many places, each with its own size, rotation and color.

fn turn(q: vec4f, v: vec3f) -> vec3f { return v + 2 * cross(q.xyz, cross(q.xyz, v) + q.w * v); }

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
  @location(3) normal: vec3f,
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
fn piece_count() -> u32 { return position_count(); }
fn piece_corner(piece: u32, corner: u32) -> vec4f {
  if (!is_point(position_at(piece))) { return NOWHERE; }
  let far = vec3<bool>((corner & 1) != 0, (corner & 2) != 0, (corner & 4) != 0);
  return to_picture(moved_to(piece, select(plot.low, plot.high, far)));
}
//#else
@vertex fn vs(@builtin(vertex_index) i: u32, @builtin(instance_index) instance: u32) -> Corner {
  let piece = listed(instance);
  var out: Corner;
  out.at = NOWHERE;
  out.piece = piece;
  if (!is_point(position_at(piece))) { return out; }
  //#if PICTURE
  //#else
  if (shows_nothing(color_at(piece))) { return out; }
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
  return out;
}

@fragment fn fs(in: Corner) -> Painted {
  var out: Painted;
  //#if CUT
  if (is_cut(in.place)) { discard; }
  //#end
  //#if PICTURE
  var color = final_color(picture_at(in.uv));
  //#else
  var color = final_color(color_at(in.piece));
  //#end
  //#if PRESENCE
  color.a *= presence_at(in.piece);
  //#end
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
  color = vec4f(lit(color.rgb, in.place, in.normal), color.a);
  //#end
  //#if PAINTED
  //#if PRESENCE
  let shown = max(presence_at(in.piece), 1e-6);
  //#else
  let shown = 1f;
  //#end
  color = repaint(color, color.a / shown, in.at, vec2f(0), in.piece);
  if (color.a <= 0) { discard; }
  //#end
  paint(&out, color, in.at.z);
  return out;
}
//#end
