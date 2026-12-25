// Triangles between points: a mesh, a surface, a polygon, a band, or the two triangles of an image.

struct Corner {
  @builtin(position) @invariant at: vec4f,
  //#if PICTURE
  @location(0) uv: vec2f,
  //#else
  @location(0) color: vec4f,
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
}

@vertex fn vs(@builtin(vertex_index) i: u32) -> Corner {
  var out: Corner;
  var p = position_at(i);
  p.z = select(0, p.z, p.z == p.z);
  out.at = to_clip(p);
  // The triangles keep the order of drawing among themselves, so all have one layer.
  out.at.z = piece_depth(0, picture_depth(out.at.z, out.at.w, plot.depth_shift), out.at.w);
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
  return out;
}

@fragment fn fs(in: Corner) -> Painted {
  var out: Painted;
  //#if CUT
  if (is_cut(in.place)) { discard; }
  //#end
  //#if PICTURE
  out.color = final_color(picture_at(in.uv));
  //#else
  out.color = final_color(in.color);
  //#end
  //#if PRESENCE
  out.color.a *= plot.presence;
  //#end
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
  out.color = vec4f(lit(out.color.rgb, in.place, in.normal), out.color.a);
  //#end
  //#if PAINTED
  //#if PRESENCE
  let shown = max(plot.presence, 1e-6);
  //#else
  let shown = 1f;
  //#end
  out.color = repaint(out.color, out.color.a / shown, in.at, vec2f(0), 0);
  if (out.color.a <= 0) { discard; }
  //#end
  paint(&out, out.color, in.at.z);
  return out;
}
