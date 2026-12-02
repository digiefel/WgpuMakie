//! Write the figure that a [`SceneGraph`] holds as an SVG document.
//!
//! Each plot keeps the geometry that the viewer's shaders give it. One unit of the SVG is one unit
//! of the figure's size in Makie, so a figure of size `(600, 400)` gives an SVG of 600 × 400.

use std::borrow::Cow;
use std::collections::HashMap;
use std::fmt::Write as _;

use glam::{Mat2, Mat3, Mat4, Quat, Vec2, Vec3, Vec4};
use wgpu_makie_proto::{
    ColorSource, ColormapData, LinesData, MeshData, PathSegment, PrimitiveKind, ScalarOrBuffer,
    ScatterData, TextData, TextureFormatKind, TypedBuffer,
};
use wgpu_makie_scene::{space_matrices, PlotEntry, SceneGraph, SpaceMatrices};

/// Write the figure as it is now as an SVG document.
pub fn write_svg(graph: &SceneGraph) -> String {
    let root = graph.scene_order.first().and_then(|id| graph.scenes.get(id));
    let [width, height] = match root {
        Some(r) => [r.state.viewport[2], r.state.viewport[3]],
        None => [graph.size[0] as f32, graph.size[1] as f32],
    };
    // The outline of each glyph of the atlas, by the bits of its texture coordinates: a sprite
    // gives those coordinates to say which glyph it draws.
    let glyphs = graph
        .glyph_metrics
        .values()
        .map(|g| (g.uv_rect.map(f32::to_bits), g.outline.as_slice()))
        .collect();
    let mut svg = Svg { out: String::new(), height, next_id: 0, glyphs };
    let _ = writeln!(
        svg.out,
        r#"<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}">"#,
        w = num(width),
        h = num(height),
    );
    for &sid in &graph.scene_order {
        svg.scene(graph, sid);
    }
    svg.out.push_str("</svg>\n");
    svg.out
}

struct Svg<'g> {
    out: String,
    /// The height of the figure, to turn Makie's upward y into the downward y of SVG.
    height: f32,
    /// The number in the next id of a clip path.
    next_id: u64,
    glyphs: HashMap<[u32; 4], &'g [PathSegment]>,
}

impl Svg<'_> {
    fn new_id(&mut self) -> String {
        self.next_id += 1;
        format!("c{}", self.next_id)
    }

    /// Draw the background of a scene and its plots, clipped to its viewport.
    fn scene(&mut self, graph: &SceneGraph, sid: u64) {
        let Some(node) = graph.scenes.get(&sid) else { return };
        let scene = &node.state;
        if !scene.visible {
            return;
        }
        let [x, y, w, h] = scene.viewport;
        let rect = format!(
            r#"x="{}" y="{}" width="{}" height="{}""#,
            num(x),
            num(self.height - y - h),
            num(w),
            num(h)
        );
        let clip = self.new_id();
        let _ = writeln!(self.out, r#"<clipPath id="{clip}"><rect {rect}/></clipPath>"#);
        let _ = writeln!(self.out, r#"<g clip-path="url(#{clip})">"#);
        if scene.clear {
            if let Some(fill) = paint("fill", scene.background) {
                let _ = writeln!(self.out, "<rect {rect} {fill}/>");
            }
        }
        let projector = Projector { viewport: scene.viewport, height: self.height };
        let is_3d = graph.is_3d_scene(sid);
        for pid in &graph.plot_order {
            let entry = &graph.plots[pid];
            if entry.payload.scene_id == sid && entry.payload.visible {
                self.plot(scene, &projector, entry, is_3d);
            }
        }
        self.out.push_str("</g>\n");
    }

    fn plot(
        &mut self,
        scene: &wgpu_makie_proto::SceneState,
        projector: &Projector,
        entry: &PlotEntry,
        is_3d: bool,
    ) {
        let payload = &entry.payload;
        let billboard = matches!(&payload.primitive, PrimitiveKind::Scatter(d) if d.billboard);
        let matrices = space_matrices(scene, payload.space, payload.markerspace, billboard);
        let model = Mat4::from_cols_array(&payload.model);
        // TODO: cut plots at their clip planes, as the shaders do.
        let _ = writeln!(self.out, r#"<g id="p{}">"#, payload.id);
        match &payload.primitive {
            PrimitiveKind::Lines(d) => self.lines(projector, matrices.space_pv * model, d),
            PrimitiveKind::Scatter(d) => self.sprites(projector, &matrices, model, &Sprites::from(d)),
            PrimitiveKind::Text(d) => self.sprites(projector, &matrices, model, &Sprites::from(d)),
            PrimitiveKind::Mesh(d) => self.mesh(projector, matrices.space_pv * model, d, is_3d),
            // TODO: meshscatter, volume and voxels.
            PrimitiveKind::MeshScatter(_) | PrimitiveKind::Volume(_) | PrimitiveKind::Voxels(_) => {}
        }
        self.out.push_str("</g>\n");
    }

    fn lines(&mut self, projector: &Projector, pv_model: Mat4, d: &LinesData) {
        let positions = f32s(&d.positions);
        let points: Vec<Option<Vec2>> = positions
            .chunks_exact(3)
            .map(|c| {
                let p = Vec3::from_slice(c);
                if p.is_finite() { projector.px(pv_model * p.extend(1.0)) } else { None }
            })
            .collect();
        let colors = Paint::new(&d.colors, d.colormap.as_ref());
        let widths = Values::new(&d.linewidth);
        // The pairs of points that a segment joins.
        let pairs: Vec<(usize, usize)> = if d.is_segments {
            (0..points.len() / 2).map(|k| (2 * k, 2 * k + 1)).collect()
        } else {
            (1..points.len()).map(|i| (i - 1, i)).collect()
        };

        if matches!(colors, Paint::One(_)) && matches!(widths, Values::One(_)) {
            // One path for the whole plot, so that its joins and dashes run on.
            let mut path = String::new();
            let mut last = usize::MAX;
            for (a, b) in pairs {
                let (Some(pa), Some(pb)) = (points[a], points[b]) else { continue };
                if a != last {
                    let _ = write!(path, "M{} {}", num(pa.x), num(pa.y));
                }
                let _ = write!(path, "L{} {}", num(pb.x), num(pb.y));
                last = b;
            }
            self.stroke(&path, colors.at(0), widths.at(0)[0], d);
        } else {
            // TODO: a gradient along each segment, instead of the mean color of its two points.
            for (a, b) in pairs {
                let (Some(pa), Some(pb)) = (points[a], points[b]) else { continue };
                let path = format!("M{} {}L{} {}", num(pa.x), num(pa.y), num(pb.x), num(pb.y));
                let color = mean(&[colors.at(a), colors.at(b)]);
                let width = 0.5 * (widths.at(a)[0] + widths.at(b)[0]);
                self.stroke(&path, color, width, d);
            }
        }
    }

    fn stroke(&mut self, path: &str, color: [f32; 4], width: f32, d: &LinesData) {
        let Some(stroke) = paint("stroke", color) else { return };
        if path.is_empty() || !(width > 0.0) {
            return;
        }
        let cap = ["butt", "square", "round"][(d.linecap as usize).min(2)];
        let join = ["miter", "bevel", "round"][(d.joinstyle as usize).min(2)];
        // Julia sends cos(π - θ), where θ is the smallest angle of a mitered join. SVG takes the
        // longest miter as a ratio of the width. Line segments have no joins, and get 4.
        let miter = if d.miter_limit.abs() <= 1.0 {
            1.0 / (0.5 * (std::f32::consts::PI - d.miter_limit.acos())).sin()
        } else {
            4.0
        };
        let _ = write!(
            self.out,
            r#"<path d="{path}" fill="none" {stroke} stroke-width="{}" stroke-linecap="{cap}" stroke-linejoin="{join}" stroke-miterlimit="{}""#,
            num(width),
            num(miter),
        );
        if let Some(dashes) = d.pattern.as_deref().and_then(|p| dash_array(p, d.pattern_length, width)) {
            let _ = write!(self.out, r#" stroke-dasharray="{dashes}""#);
        }
        self.out.push_str("/>\n");
    }

    /// Draw each marker or glyph as a path, in the same quad as the sprite shader.
    fn sprites(&mut self, projector: &Projector, m: &SpaceMatrices, model: Mat4, d: &Sprites) {
        let builtin = marker_shape(d.sdf_shape);
        let positions = f32s(d.positions);
        let colors = Paint::new(d.colors, d.colormap);
        let strokecolors = Paint::new(d.strokecolor, None);
        let (quad_scale, quad_offset) = (Values::new(d.quad_scale), Values::new(d.quad_offset));
        let (marker_offset, rotation) = (Values::new(d.marker_offset), Values::new(d.rotation));
        let sdf_uv = Values::new(d.sdf_uv);
        let f32c = Vec3::from(d.f32c_scale);
        let m_trans = if d.transform_marker { model } else { Mat4::IDENTITY };
        for (i, p) in positions.chunks_exact(3).enumerate() {
            let p = Vec3::from_slice(p);
            // Shapes are given in the coordinates of the sprite's texture: (0, 0) at the top left
            // of the quad and (1, 1) at its bottom right.
            let shape = match &builtin {
                Some(shape) => shape.as_slice(),
                None => match self.glyphs.get(&sdf_uv.at(i).map(f32::to_bits)) {
                    Some(outline) => *outline,
                    None => continue,
                },
            };
            if !p.is_finite() || shape.is_empty() {
                continue;
            }
            let size = f32c.truncate() * Vec2::from_slice(&quad_scale.at(i)[..2]);
            let offset = f32c.truncate() * Vec2::from_slice(&quad_offset.at(i)[..2]);
            let marker_offset = f32c * Vec3::from_slice(&marker_offset.at(i)[..3]);
            if size.x.abs() < 1e-9 || size.y.abs() < 1e-9 {
                continue;
            }
            let pre = m.preprojection * (model * p.extend(1.0));
            let anchor = pre.truncate() / pre.w + Mat3::from_mat4(m_trans) * marker_offset;
            let anchor = m.marker_pv * anchor.extend(1.0);
            let r = rotation.at(i);
            let rotation = Quat::from_xyzw(r[0], r[1], r[2], r[3]);
            let trans = m.marker_pv * Mat4::from_quat(rotation) * m_trans;
            // A corner of the quad, from (-0.5, -0.5) at its bottom left to (0.5, 0.5) at its top right.
            let corner = |l: Vec2| {
                let q = offset + 0.5 * size + size * l;
                projector.px(anchor + trans * Vec4::new(q.x, q.y, 0.0, 0.0))
            };
            let (Some(p00), Some(p10), Some(p01)) =
                (corner(Vec2::new(-0.5, -0.5)), corner(Vec2::new(0.5, -0.5)), corner(Vec2::new(-0.5, 0.5)))
            else {
                continue;
            };
            let uv = UvMap { origin: p01, u: p10 - p00, v: p00 - p01 };
            let Some(fill) = paint("fill", colors.at(i)) else { continue };
            let _ = write!(self.out, r#"<path d="{}" {fill}"#, uv.path(shape));
            if d.strokewidth > 0.0 {
                // Makie draws the stroke outside the marker. A stroke twice as wide, under the
                // fill, shows only its outer half.
                // TODO: strokes inside the marker, for a negative strokewidth, and glow.
                if let Some(stroke) = paint("stroke", strokecolors.at(i)) {
                    let _ = write!(
                        self.out,
                        r#" {stroke} stroke-width="{}" paint-order="stroke""#,
                        num(2.0 * d.strokewidth)
                    );
                }
            }
            self.out.push_str("/>\n");
        }
    }

    fn mesh(&mut self, projector: &Projector, pv_model: Mat4, d: &MeshData, is_3d: bool) {
        let positions = f32s(&d.positions);
        let faces = d.faces.as_u32_vec().unwrap_or_default();
        // Each vertex on the SVG, with its depth.
        let vertices: Vec<Option<(Vec2, f32)>> = positions
            .chunks_exact(3)
            .map(|c| {
                let mut p = Vec3::from_slice(c);
                if p.z.is_nan() {
                    p.z = 0.0;
                }
                let clip = pv_model * p.extend(1.0);
                projector.px(clip).map(|q| (q, clip.z / clip.w))
            })
            .collect();
        let mut triangles: Vec<[usize; 3]> = faces
            .chunks_exact(3)
            .map(|f| [f[0] as usize, f[1] as usize, f[2] as usize])
            .filter(|t| t.iter().all(|&i| vertices.get(i).is_some_and(|v| v.is_some())))
            .collect();
        let at = |i: usize| vertices[i].unwrap();
        if is_3d {
            // The farthest triangles first, so that nearer ones cover them.
            // TODO: sort the triangles of all plots of the scene together, and shade them.
            let depth = |t: &[usize; 3]| t.iter().map(|&i| at(i).1).sum::<f32>();
            triangles.sort_by(|a, b| depth(b).total_cmp(&depth(a)));
        }
        let triangle_path = |path: &mut String, t: &[usize; 3]| {
            let [a, mut b, mut c] = t.map(|i| at(i).0);
            // Turn every triangle the same way, so that the nonzero fill joins them without seams.
            if (b - a).perp_dot(c - a) < 0.0 {
                std::mem::swap(&mut b, &mut c);
            }
            let _ = write!(
                path,
                "M{} {}L{} {}L{} {}Z",
                num(a.x), num(a.y), num(b.x), num(b.y), num(c.x), num(c.y)
            );
        };

        match &d.colors {
            ColorSource::Texture2D { .. } if d.uvs.is_some() => {
                let mut outline = String::new();
                triangles.iter().for_each(|t| triangle_path(&mut outline, t));
                self.textured_mesh(d, &outline, &triangles, &|i| at(i).0);
            }
            ColorSource::Uniform { rgba } => {
                let mut path = String::new();
                triangles.iter().for_each(|t| triangle_path(&mut path, t));
                if let (false, Some(fill)) = (path.is_empty(), paint("fill", *rgba)) {
                    let _ = writeln!(self.out, r#"<path d="{path}" {fill}/>"#);
                }
            }
            colors => {
                // One path for each run of triangles of the same color.
                // TODO: blend the colors of the three vertices, instead of their mean.
                let colors = Paint::new(colors, d.colormap.as_ref());
                let mut run: Option<(String, String)> = None;
                for t in &triangles {
                    let Some(fill) = paint("fill", mean(&t.map(|i| colors.at(i)))) else { continue };
                    if run.as_ref().is_some_and(|(f, _)| *f != fill) {
                        let (f, path) = run.take().unwrap();
                        let _ = writeln!(self.out, r#"<path d="{path}" {f}/>"#);
                    }
                    let (_, path) = run.get_or_insert_with(|| (fill, String::new()));
                    triangle_path(path, t);
                }
                if let Some((f, path)) = run {
                    let _ = writeln!(self.out, r#"<path d="{path}" {f}/>"#);
                }
            }
        }
    }

    /// Draw a mesh colored by a texture, such as an image or a heatmap, as that texture in a PNG,
    /// stretched over the mesh and clipped to it.
    fn textured_mesh(&mut self, d: &MeshData, outline: &str, triangles: &[[usize; 3]], at: &dyn Fn(usize) -> Vec2) {
        let ColorSource::Texture2D { width, height, format, interpolate, data } = &d.colors else { return };
        let uvs = f32s(d.uvs.as_ref().unwrap());
        let uv_transform = Mat3::from_cols_array(&d.uv_transform);
        let size = Vec2::new(*width as f32, *height as f32);
        // The point of the texture, in texels, at a vertex.
        let texel = |i: usize| {
            let uv = Vec2::from_slice(&uvs[2 * i..2 * i + 2]);
            (uv_transform * uv.extend(1.0)).truncate() * size
        };
        // The affine map from texels to the SVG, from the first triangle that has an area.
        // TODO: meshes that bend the texture, such as a surface, need a map for each triangle.
        let map = triangles.iter().find_map(|t| {
            let (s, p) = (t.map(|i| texel(i)), t.map(|i| at(i)));
            let texels = Mat2::from_cols(s[1] - s[0], s[2] - s[0]);
            if texels.determinant().abs() < 1e-9 {
                return None;
            }
            let m = Mat2::from_cols(p[1] - p[0], p[2] - p[0]) * texels.inverse();
            Some((m, p[0] - m * s[0]))
        });
        let Some((m, o)) = map else { return };
        let rgba: Vec<u8> = match format {
            TextureFormatKind::Rgba8 => data.as_u8_slice().to_vec(),
            TextureFormatKind::R32f => {
                let cmap = d.colormap.as_ref();
                f32s(data)
                    .iter()
                    .flat_map(|&v| cmap.map(|c| colormap(c, v)).unwrap_or([0.0, 0.0, 0.0, 1.0]))
                    .map(|x| (x.clamp(0.0, 1.0) * 255.0).round() as u8)
                    .collect()
            }
        };
        let Some(png) = encode_png(&rgba, *width, *height) else { return };
        let clip = self.new_id();
        let rendering = if *interpolate { "" } else { r#" style="image-rendering:pixelated""# };
        let _ = writeln!(
            self.out,
            r#"<clipPath id="{clip}"><path d="{outline}"/></clipPath><g clip-path="url(#{clip})"><image width="{width}" height="{height}" preserveAspectRatio="none" transform="matrix({} {} {} {} {} {})"{rendering} href="data:image/png;base64,{}"/></g>"#,
            m.x_axis.x, m.x_axis.y, m.y_axis.x, m.y_axis.y, o.x, o.y,
            base64(&png),
        );
    }
}

/// Turns clip space into the coordinates of the SVG, within the viewport of a scene.
struct Projector {
    viewport: [f32; 4],
    height: f32,
}

impl Projector {
    /// The point of the SVG at a point in clip space, if it is in front of the camera.
    fn px(&self, clip: Vec4) -> Option<Vec2> {
        if !(clip.w > 1e-9) {
            return None;
        }
        let ndc = clip.truncate() / clip.w;
        if !ndc.x.is_finite() || !ndc.y.is_finite() {
            return None;
        }
        let [x, y, w, h] = self.viewport;
        Some(Vec2::new(x + (0.5 * ndc.x + 0.5) * w, self.height - (y + (0.5 * ndc.y + 0.5) * h)))
    }
}

/// Places the texture coordinates of a sprite on the SVG.
struct UvMap {
    origin: Vec2,
    u: Vec2,
    v: Vec2,
}

impl UvMap {
    fn at(&self, uv: Vec2) -> Vec2 {
        self.origin + uv.x * self.u + uv.y * self.v
    }

    /// The path of a shape given in texture coordinates. An affine map keeps Bézier curves, so
    /// mapping their control points is exact.
    fn path(&self, shape: &[PathSegment]) -> String {
        let mut out = String::new();
        let point = |out: &mut String, p: [f32; 2]| {
            let p = self.at(Vec2::from(p));
            let _ = write!(out, "{} {} ", num(p.x), num(p.y));
        };
        for s in shape {
            match *s {
                PathSegment::Move { to } => {
                    out.push('M');
                    point(&mut out, to);
                }
                PathSegment::Line { to } => {
                    out.push('L');
                    point(&mut out, to);
                }
                PathSegment::Quad { control, to } => {
                    out.push('Q');
                    point(&mut out, control);
                    point(&mut out, to);
                }
                PathSegment::Cubic { control1, control2, to } => {
                    out.push('C');
                    point(&mut out, control1);
                    point(&mut out, control2);
                    point(&mut out, to);
                }
                PathSegment::Close => out.push('Z'),
            }
        }
        out
    }
}

/// The outline of a marker shape of the sprite shader, in texture coordinates: 0 is a circle,
/// 1 a rectangle, 2 a rounded rectangle and 4 a triangle. Shape 3 comes from the glyph atlas.
fn marker_shape(sdf_shape: u32) -> Option<Vec<PathSegment>> {
    use PathSegment::*;
    match sdf_shape {
        0 => Some(rounded_box(0.0, 1.0, 0.5)),
        1 => Some(vec![
            Move { to: [0.0, 0.0] },
            Line { to: [1.0, 0.0] },
            Line { to: [1.0, 1.0] },
            Line { to: [0.0, 1.0] },
            Close,
        ]),
        2 => Some(rounded_box(0.0, 1.0, 0.2)),
        // The upper half of a diamond with corners 0.25 from the center, as in `sdf_triangle`.
        4 => Some(vec![Move { to: [0.25, 0.5] }, Line { to: [0.75, 0.5] }, Line { to: [0.5, 0.25] }, Close]),
        _ => None,
    }
}

/// A square from `lo` to `hi` with corners rounded by `r`. With `r` half the side, it is a circle.
fn rounded_box(lo: f32, hi: f32, r: f32) -> Vec<PathSegment> {
    use PathSegment::*;
    // The distance of a control point from its corner, for a quarter circle drawn as a cubic Bézier.
    let k = r * (1.0 - 0.552_284_8);
    let arc = |control1, control2, to| Cubic { control1, control2, to };
    vec![
        Move { to: [lo + r, lo] },
        Line { to: [hi - r, lo] },
        arc([hi - k, lo], [hi, lo + k], [hi, lo + r]),
        Line { to: [hi, hi - r] },
        arc([hi, hi - k], [hi - k, hi], [hi - r, hi]),
        Line { to: [lo + r, hi] },
        arc([lo + k, hi], [lo, hi - k], [lo, hi - r]),
        Line { to: [lo, lo + r] },
        arc([lo, lo + k], [lo + k, lo], [lo + r, lo]),
        Close,
    ]
}

/// The attributes that scatter and text plots share: both draw a sprite at each point.
struct Sprites<'a> {
    positions: &'a TypedBuffer,
    colors: &'a ColorSource,
    colormap: Option<&'a ColormapData>,
    strokecolor: &'a ColorSource,
    strokewidth: f32,
    quad_scale: &'a ScalarOrBuffer,
    quad_offset: &'a ScalarOrBuffer,
    marker_offset: &'a ScalarOrBuffer,
    rotation: &'a ScalarOrBuffer,
    sdf_uv: &'a ScalarOrBuffer,
    sdf_shape: u32,
    transform_marker: bool,
    f32c_scale: [f32; 3],
}

impl<'a> From<&'a ScatterData> for Sprites<'a> {
    fn from(d: &'a ScatterData) -> Self {
        Sprites {
            positions: &d.positions,
            colors: &d.colors,
            colormap: d.colormap.as_ref(),
            strokecolor: &d.strokecolor,
            strokewidth: d.strokewidth,
            quad_scale: &d.quad_scale,
            quad_offset: &d.quad_offset,
            marker_offset: &d.marker_offset,
            rotation: &d.rotation,
            sdf_uv: &d.sdf_uv,
            sdf_shape: d.sdf_shape,
            transform_marker: d.transform_marker,
            f32c_scale: d.f32c_scale,
        }
    }
}

impl<'a> From<&'a TextData> for Sprites<'a> {
    fn from(d: &'a TextData) -> Self {
        Sprites {
            positions: &d.positions,
            colors: &d.colors,
            colormap: d.colormap.as_ref(),
            strokecolor: &d.strokecolor,
            strokewidth: d.strokewidth,
            quad_scale: &d.quad_scale,
            quad_offset: &d.quad_offset,
            marker_offset: &d.marker_offset,
            rotation: &d.rotation,
            sdf_uv: &d.sdf_uv,
            // Every glyph comes from the atlas.
            sdf_shape: 3,
            transform_marker: d.transform_marker,
            f32c_scale: d.f32c_scale,
        }
    }
}

/// The colors of a plot, one for each point.
enum Paint<'a> {
    One([f32; 4]),
    Rgba(Cow<'a, [f32]>),
    Scalar(Cow<'a, [f32]>, Option<&'a ColormapData>),
}

impl<'a> Paint<'a> {
    fn new(source: &'a ColorSource, cmap: Option<&'a ColormapData>) -> Self {
        match source {
            ColorSource::Uniform { rgba } => Paint::One(*rgba),
            ColorSource::PerVertexRgba { data } => Paint::Rgba(f32s(data)),
            ColorSource::PerVertexScalar { data } => Paint::Scalar(f32s(data), cmap),
            ColorSource::Texture2D { .. } => Paint::One([0.0, 0.0, 0.0, 1.0]),
        }
    }

    fn at(&self, i: usize) -> [f32; 4] {
        match self {
            Paint::One(c) => *c,
            Paint::Rgba(v) => {
                let i = i.min(v.len() / 4 - 1);
                [v[4 * i], v[4 * i + 1], v[4 * i + 2], v[4 * i + 3]]
            }
            Paint::Scalar(v, cmap) => {
                let x = v[i.min(v.len() - 1)];
                cmap.map(|c| colormap(c, x)).unwrap_or([0.0, 0.0, 0.0, 1.0])
            }
        }
    }
}

/// An attribute of a plot: one value for all points, or one for each.
enum Values<'a> {
    One([f32; 4]),
    Many(Cow<'a, [f32]>, usize),
}

impl<'a> Values<'a> {
    fn new(v: &'a ScalarOrBuffer) -> Self {
        match v {
            ScalarOrBuffer::Scalar1(x) => Values::One([*x, 0.0, 0.0, 0.0]),
            ScalarOrBuffer::Scalar2([x, y]) => Values::One([*x, *y, 0.0, 0.0]),
            ScalarOrBuffer::Scalar3([x, y, z]) => Values::One([*x, *y, *z, 0.0]),
            ScalarOrBuffer::Scalar4(q) => Values::One(*q),
            ScalarOrBuffer::Buffer { stride, data } => Values::Many(f32s(data), (*stride).max(1) as usize),
        }
    }

    fn at(&self, i: usize) -> [f32; 4] {
        match self {
            Values::One(v) => *v,
            Values::Many(v, stride) => {
                let i = i.min(v.len() / stride - 1);
                let mut out = [0.0; 4];
                out[..*stride.min(&4)].copy_from_slice(&v[stride * i..stride * i + stride.min(&4)]);
                out
            }
        }
    }
}

/// The color of a value through a colormap, sampled as the shaders sample its texture.
fn colormap(c: &ColormapData, x: f32) -> [f32; 4] {
    let [lo, hi] = c.range;
    if x.is_nan() {
        return c.nan_color;
    } else if x < lo {
        return c.lowclip;
    } else if x > hi {
        return c.highclip;
    }
    let bytes = c.rgba.as_u8_slice();
    let n = bytes.len() / 4;
    if n == 0 {
        return c.nan_color;
    }
    let color = |i: usize| -> [f32; 4] { std::array::from_fn(|k| bytes[4 * i + k] as f32 / 255.0) };
    let t = ((x - lo) / (hi - lo).max(1e-20)).clamp(0.0, 1.0) * (n - 1) as f32;
    if c.nearest {
        return color(t.round() as usize);
    }
    let (i, f) = (t.floor() as usize, t.fract());
    let (a, b) = (color(i), color((i + 1).min(n - 1)));
    std::array::from_fn(|k| a[k] + f * (b[k] - a[k]))
}

/// A dash pattern of Makie as an SVG dash array, in the units of the SVG. Makie gives the pattern
/// as a signed distance, sampled evenly over one period, that is below 0 where the line is drawn.
fn dash_array(pattern: &[f32], pattern_length: f32, width: f32) -> Option<String> {
    if pattern.iter().all(|&s| s < 0.0) {
        return None;
    }
    let step = pattern_length * width / pattern.len() as f32;
    // The lengths of the drawn runs and the gaps, in turn, starting with a drawn run.
    let mut runs = Vec::new();
    let (mut drawn, mut count) = (true, 0);
    for &s in pattern {
        if (s < 0.0) != drawn {
            runs.push(count as f32 * step);
            (drawn, count) = (!drawn, 0);
        }
        count += 1;
    }
    runs.push(count as f32 * step);
    // An odd list repeats with dashes and gaps swapped, so end it with an empty gap.
    if runs.len() % 2 == 1 {
        runs.push(0.0);
    }
    Some(runs.iter().map(|&r| num(r)).collect::<Vec<_>>().join(" "))
}

fn mean(colors: &[[f32; 4]]) -> [f32; 4] {
    let n = colors.len() as f32;
    std::array::from_fn(|k| colors.iter().map(|c| c[k]).sum::<f32>() / n)
}

/// An SVG color attribute, such as `fill`, with its opacity. Nothing for a color that is fully
/// transparent.
fn paint(name: &str, c: [f32; 4]) -> Option<String> {
    if !(c[3] > 0.0) {
        return None;
    }
    let [r, g, b] = [c[0], c[1], c[2]].map(|x| (x.clamp(0.0, 1.0) * 255.0).round() as u8);
    let mut out = format!(r##"{name}="#{r:02x}{g:02x}{b:02x}""##);
    if c[3] < 1.0 {
        let _ = write!(out, r#" {name}-opacity="{}""#, num(c[3]));
    }
    Some(out)
}

/// A number with at most two decimals, and no trailing zeros.
fn num(x: f32) -> String {
    let s = format!("{x:.2}");
    let s = s.trim_end_matches('0').trim_end_matches('.');
    if s == "-0" { "0".into() } else { s.into() }
}

fn f32s(b: &TypedBuffer) -> Cow<'_, [f32]> {
    b.as_f32().unwrap_or(Cow::Borrowed(&[]))
}

fn encode_png(rgba: &[u8], width: u32, height: u32) -> Option<Vec<u8>> {
    let mut out = Vec::new();
    let mut encoder = png::Encoder::new(&mut out, width, height);
    encoder.set_color(png::ColorType::Rgba);
    encoder.set_depth(png::BitDepth::Eight);
    encoder.write_header().ok()?.write_image_data(rgba).ok()?;
    Some(out)
}

fn base64(bytes: &[u8]) -> String {
    const DIGITS: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(bytes.len().div_ceil(3) * 4);
    for chunk in bytes.chunks(3) {
        let n = chunk.iter().enumerate().fold(0u32, |n, (k, &b)| n | (b as u32) << (16 - 8 * k));
        for k in 0..4 {
            if k <= chunk.len() {
                out.push(DIGITS[(n >> (18 - 6 * k) & 63) as usize] as char);
            } else {
                out.push('=');
            }
        }
    }
    out
}

