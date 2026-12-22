//! Which plots lie in one plane at a fixed depth, as the plots of a 2D axis do. In such a plot, the order of
//! drawing decides what hides what, and `layers.rs` of the renderer turns that order into depths.

use crate::scene::space_matrices;
use glam::{Mat4, Vec4};
use wgpu_makie_proto::{PlotPayload, PrimitiveKind, ScalarOrBuffer, SceneState, TypedBuffer};

/// The z of the points of a flat plot, and that of the offset of its markers.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Plane {
    points: f32,
    offset: f32,
}

/// The plane of a plot whose points all have the same z and whose markers aren't tilted.
pub fn plane_of(primitive: &PrimitiveKind) -> Option<Plane> {
    let (points, markers) = match primitive {
        PrimitiveKind::Lines(d) => (&d.positions, None),
        PrimitiveKind::Mesh(d) => (&d.positions, None),
        PrimitiveKind::Scatter(d) => (&d.positions, Some((&d.marker_offset, &d.rotation))),
        PrimitiveKind::Text(d) => (&d.positions, Some((&d.marker_offset, &d.rotation))),
        PrimitiveKind::MeshScatter(_) | PrimitiveKind::Volume(_) | PrimitiveKind::Voxels(_) => return None,
    };
    let points = only_value(points, 3, 2)?;
    let offset = match markers {
        Some((offset, rotation)) => {
            // A rotation within the plane has no x and y in its quaternion.
            let tilted = (0..2).any(|k| element(rotation, k) != Some(0.0));
            if tilted {
                return None;
            }
            element(offset, 2)?
        }
        None => 0.0,
    };
    Some(Plane { points, offset })
}

/// The `k`-th number of a value, if it is the same for every point. A number that is missing counts as 0.
fn element(value: &ScalarOrBuffer, k: usize) -> Option<f32> {
    let given: &[f32] = match value {
        ScalarOrBuffer::Scalar1(v) => std::slice::from_ref(v),
        ScalarOrBuffer::Scalar2(v) => v,
        ScalarOrBuffer::Scalar3(v) => v,
        ScalarOrBuffer::Scalar4(v) => v,
        ScalarOrBuffer::Buffer { stride, data } => return if k < usize::from(*stride) { only_value(data, usize::from(*stride), k) } else { Some(0.0) },
    };
    Some(given.get(k).copied().unwrap_or(0.0))
}

/// The `k`-th of each `stride` numbers, if it is always the same. Points without an x or y, which break a
/// line, may have any z, and a missing z counts as 0, as in `mesh.wgsl`.
fn only_value(data: &TypedBuffer, stride: usize, k: usize) -> Option<f32> {
    let values = data.as_f32().ok()?;
    let mut found = None;
    for value in values.chunks_exact(stride).filter(|value| !(k == 2 && (value[0].is_nan() || value[1].is_nan()))) {
        let z = if value[k].is_nan() { 0.0 } else { value[k] };
        if *found.get_or_insert(z) != z {
            return None;
        }
    }
    Some(found.unwrap_or(0.0))
}

/// The depth of a plot in `plane`, from 0 for the nearest to 1 for the farthest, or `None` if the camera
/// looks at the plane from an angle or the plot is outside the depths that it shows.
pub fn depth_of(plane: Plane, payload: &PlotPayload, scene: &SceneState) -> Option<f32> {
    let (billboard, scale, turns_offset) = match &payload.primitive {
        PrimitiveKind::Scatter(d) => (d.billboard, d.f32c_scale[2], d.transform_marker),
        PrimitiveKind::Text(d) => (false, d.f32c_scale[2], d.transform_marker),
        _ => (false, 1.0, false),
    };
    let matrices = space_matrices(scene, payload.space, payload.markerspace, billboard);
    let model = Mat4::from_cols_array(&payload.model);
    let z = match &payload.primitive {
        PrimitiveKind::Scatter(_) | PrimitiveKind::Text(_) => {
            let offset = scale * plane.offset;
            let offset = if turns_offset { across(&model)?; model.z_axis.z * offset } else { offset };
            let at = across(&(matrices.preprojection * model))? * Vec4::new(0.0, 0.0, plane.points, 1.0);
            across(&matrices.marker_pv)? * Vec4::new(0.0, 0.0, at.z + offset, 1.0)
        }
        _ => across(&(matrices.space_pv * model))? * Vec4::new(0.0, 0.0, plane.points, 1.0),
    }
    .z;
    // `lines.wgsl` adds the shift before it halves the depth.
    let depth = match &payload.primitive {
        PrimitiveKind::Lines(_) => (z + payload.depth_shift) * 0.5 + 0.5,
        _ => z * 0.5 + 0.5 + payload.depth_shift,
    };
    // As `depth.wgsl` does at the edge of what the camera shows.
    let shown = depth.clamp(0.0, 1.0);
    ((depth - shown).abs() <= 1e-6).then_some(shown)
}

/// Whether the depth of a point of the plot depends on only one of its coordinates x, y and z, as in a 2D axis or in a
/// 3D scene seen from straight above.
pub fn looks_along_axis(payload: &PlotPayload, scene: &SceneState) -> bool {
    let to_clip = space_matrices(scene, payload.space, payload.markerspace, false).space_pv * Mat4::from_cols_array(&payload.model);
    let changes = [to_clip.x_axis, to_clip.y_axis, to_clip.z_axis].map(|axis| axis.z.abs().max(axis.w.abs()));
    let largest = changes.into_iter().fold(0.0, f32::max);
    changes.into_iter().filter(|&change| change > 1e-6 * largest).count() <= 1
}

/// `matrix`, if the z and w that it gives don't depend on x and y, and w stays 1.
fn across(matrix: &Mat4) -> Option<Mat4> {
    let (z, w) = (matrix.row(2), matrix.row(3));
    (z.x == 0.0 && z.y == 0.0 && w.truncate() == glam::Vec3::ZERO && (w.w - 1.0).abs() < 1e-5).then_some(*matrix)
}
