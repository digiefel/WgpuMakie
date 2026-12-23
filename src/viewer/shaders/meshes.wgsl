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

@vertex fn vs(@builtin(vertex_index) i: u32, @builtin(instance_index) piece: u32) -> Corner {
  var out: Corner;
  out.at = NOWHERE;
  out.piece = piece;
  let center = position_at(piece);
  if (!is_point(center)) { return out; }
  let moved = turn(rotation_at(piece), size_at(piece) * corner_at(i)) * plot.scale;
  var place = (plot.model * vec4f(center, 1)).xyz + moved;
  if (plot.transform_marker > 0) { place = (plot.model * vec4f(center + moved, 1)).xyz; }
  out.at = scene.to_clip[u32(plot.space)] * vec4f(place, 1);
  out.at.z = picture_depth(out.at.z, out.at.w, plot.depth_shift);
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
  if (color.a <= 0) { discard; }
  //#if NUMBERS
  if (color.a <= FAINT) { discard; }
  out.part = numbered(in.piece);
  //#end
  //#if LIT
  color = vec4f(lit(color.rgb, in.place, in.normal), color.a);
  //#end
  paint(&out, color, in.at.z);
  return out;
}
