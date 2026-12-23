// Triangles between points: a mesh, a polygon, a band, or the two triangles of an image.

struct Corner {
  @builtin(position) @invariant at: vec4f,
  //#if PICTURE
  @location(0) uv: vec2f,
  //#else
  @location(0) color: vec4f,
  //#end
  //#if CUT
  @location(1) place: vec3f,
  //#end
}

@vertex fn vs(@builtin(vertex_index) i: u32) -> Corner {
  var out: Corner;
  var p = position_at(i);
  p.z = select(0, p.z, p.z == p.z);
  out.at = to_clip(p);
  out.at.z = picture_depth(out.at.z, out.at.w, plot.depth_shift);
  //#if PICTURE
  out.uv = (plot.uv_transform * vec4f(uv_at(i), 1, 0)).xy;
  //#else
  out.color = color_at(i);
  //#end
  //#if CUT
  out.place = p;
  //#end
  return out;
}

@fragment fn fs(in: Corner) -> Painted {
  var out: Painted;
  //#if CUT
  for (var k = 0u; k < clip_planes_count(); k++) {
    if (inside_plane(in.place, k) < 0) { discard; }
  }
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
  out.color = covering(out.color);
  return out;
}
