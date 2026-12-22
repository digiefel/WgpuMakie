//! The camera of 3D scenes, which the viewer turns, pans and zooms itself. Makie zooms and pans
//! 2D axes in Julia, from the pointer and key events that the viewer sends.

use crate::scene::{SceneGraph, SceneNode};
use glam::{Mat4, Vec3};
use wgpu_makie_proto::{AxisMeta, AxisScale, LayoutBlockKind};

/// The pixels of a touchpad scroll that make one step of a scroll, as one notch of a mouse wheel.
pub const PIXELS_PER_STEP: f64 = 40.0;
/// The share of an axis that one step of a scroll zooms out of: Makie's default `zoomspeed`. A
/// pinch on a touchpad becomes the scroll that zooms as much.
pub const ZOOM_PER_STEP: f64 = 0.1;

#[derive(Debug, Clone)]
pub struct Active3DGesture {
    pub button: u8,
    pub scene_id: u64,
    pub last_px: [f64; 2],
}

#[derive(Debug, Clone)]
pub enum InteractionUpdate {
    None,
    Camera3D(u64, [f32; 3], [f32; 3], [f32; 3], f32),
}

#[derive(Debug, Default)]
pub struct CameraController {
    pub gesture_3d: Option<Active3DGesture>,
}

pub fn apply_scale(v: f64, scale: AxisScale) -> f64 {
    match scale {
        AxisScale::Log10 => v.log10(),
        AxisScale::Log2 => v.log2(),
        AxisScale::Ln => v.ln(),
        _ => v,
    }
}

pub fn inverse_scale(v: f64, scale: AxisScale) -> f64 {
    match scale {
        AxisScale::Log10 => 10f64.powf(v),
        AxisScale::Log2 => 2f64.powf(v),
        AxisScale::Ln => v.exp(),
        _ => v,
    }
}

/// The coordinate that the points of a plot have for the value `v` on the axis, in x (`dim` 0) or y (1).
fn value_to_point(axis: &AxisMeta, dim: usize, v: f64) -> f64 {
    axis.rescaling.scale[dim] * apply_scale(v, [axis.xscale, axis.yscale][dim]) + axis.rescaling.offset[dim]
}

/// The value on the axis of a coordinate of a point, in x (`dim` 0) or y (1).
pub fn point_to_value(axis: &AxisMeta, dim: usize, p: f64) -> f64 {
    let scaled = (p - axis.rescaling.offset[dim]) / axis.rescaling.scale[dim];
    inverse_scale(scaled, [axis.xscale, axis.yscale][dim])
}

/// Build an OpenGL-convention orthographic projection matrix matching Makie's `orthographicprojection`.
pub fn makie_ortho(left: f32, right: f32, bottom: f32, top: f32, znear: f32, zfar: f32) -> [f32; 16] {
    let rl = if (right - left).abs() < 1e-12 { 1.0 } else { right - left };
    let tb = if (top - bottom).abs() < 1e-12 { 1.0 } else { top - bottom };
    let fn_ = if (zfar - znear).abs() < 1e-12 { 1.0 } else { zfar - znear };
    Mat4::from_cols_array(&[
        2.0 / rl,
        0.0,
        0.0,
        0.0,
        0.0,
        2.0 / tb,
        0.0,
        0.0,
        0.0,
        0.0,
        -2.0 / fn_,
        0.0,
        -(right + left) / rl,
        -(top + bottom) / tb,
        -(zfar + znear) / fn_,
        1.0,
    ])
    .to_cols_array()
}

/// Compute local 2D projection/view matrices from `AxisMeta` limits and scales.
pub fn recompute_2d_axis_camera(axis: &AxisMeta, scene: &mut SceneNode) {
    let [xmin, ymin, xmax, ymax] = [0, 1, 2, 3].map(|i| value_to_point(axis, i % 2, axis.limits[i]) as f32);
    if !xmin.is_finite() || !xmax.is_finite() || !ymin.is_finite() || !ymax.is_finite() {
        return;
    }
    let (l, r) = if axis.xreversed { (xmax, xmin) } else { (xmin, xmax) };
    let (b, t) = if axis.yreversed { (ymax, ymin) } else { (ymin, ymax) };
    let proj = makie_ortho(l, r, b, t, -10_000.0, 10_000.0);
    let view = Mat4::IDENTITY.to_cols_array();
    scene.state.camera.projection = proj;
    scene.state.camera.view = view;
    scene.state.camera.projectionview = proj;
}

fn inside_rect(px: [f64; 2], rect: [f32; 4]) -> bool {
    let x0 = rect[0] as f64;
    let y0 = rect[1] as f64;
    let w = rect[2] as f64;
    let h = rect[3] as f64;
    px[0] >= x0 && px[0] <= x0 + w && px[1] >= y0 && px[1] <= y0 + h
}

/// The topmost visible 3D scene under `pos_px`.
fn scene_3d_at(graph: &SceneGraph, pos_px: [f64; 2]) -> Option<u64> {
    let mut hit = None;
    for sid in graph.scene_render_groups().concat() {
        if let Some(s) = graph.scenes.get(&sid) {
            if s.state.visible && s.state.camera.is_3d && inside_rect(pos_px, s.state.viewport) {
                hit = Some(sid);
            }
        }
    }
    hit
}

fn camera_update(scene_id: u64, node: &SceneNode) -> InteractionUpdate {
    let c = &node.state.camera;
    InteractionUpdate::Camera3D(scene_id, c.eyeposition, c.lookat, c.upvector, c.fov)
}

pub fn point_inside_legend(graph: &SceneGraph, pos_px: [f64; 2]) -> bool {
    let Some(layout) = &graph.layout else {
        return false;
    };
    for b in layout.blocks.iter().rev() {
        if matches!(b.kind, LayoutBlockKind::Legend | LayoutBlockKind::Inset)
            && inside_rect(pos_px, b.bbox_px)
        {
            return b.kind == LayoutBlockKind::Legend;
        }
    }
    false
}

impl CameraController {
    /// End the gesture in progress.
    pub fn cancel(&mut self) {
        self.gesture_3d = None;
    }

    /// Put the camera of the 3D scene under `pos_px` back where it started.
    pub fn reset_at(&mut self, graph: &mut SceneGraph, pos_px: [f64; 2]) -> InteractionUpdate {
        let Some(scene_id) = scene_3d_at(graph, pos_px) else {
            return InteractionUpdate::None;
        };
        let Some(node) = graph.scenes.get_mut(&scene_id) else {
            return InteractionUpdate::None;
        };
        node.state.camera = node.initial_camera.clone();
        let update = camera_update(scene_id, node);
        graph.revision += 1;
        update
    }

    /// Start turning (`button` 0, left) or panning (1, right) the 3D scene under `pos_px`, in
    /// Makie's pixels from the bottom left. Ctrl or Cmd with the left button resets the camera.
    /// `modifiers`: bit 0 = Shift, bit 1 = Ctrl/Cmd, bit 2 = Alt.
    pub fn on_pointer_down(
        &mut self,
        graph: &mut SceneGraph,
        pos_px: [f64; 2],
        button: u8,
        modifiers: u8,
    ) -> InteractionUpdate {
        if (modifiers & 0b0010) != 0 && button == 0 {
            return self.reset_at(graph, pos_px);
        }
        if let Some(scene_id) = scene_3d_at(graph, pos_px) {
            self.gesture_3d = Some(Active3DGesture { button, scene_id, last_px: pos_px });
        }
        InteractionUpdate::None
    }

    pub fn on_pointer_move(&mut self, graph: &mut SceneGraph, pos_px: [f64; 2]) -> InteractionUpdate {
        let Some(g) = self.gesture_3d.as_mut() else {
            return InteractionUpdate::None;
        };
        let dx = (pos_px[0] - g.last_px[0]) as f32;
        let dy = (pos_px[1] - g.last_px[1]) as f32;
        g.last_px = pos_px;
        let Some(scene) = graph.scenes.get_mut(&g.scene_id) else {
            return InteractionUpdate::None;
        };
        orbit_or_pan_3d(scene, g.button, dx, dy);
        camera_update(g.scene_id, scene)
    }

    pub fn on_pointer_up(&mut self, _graph: &mut SceneGraph, _pos_px: [f64; 2]) -> InteractionUpdate {
        self.gesture_3d = None;
        InteractionUpdate::None
    }

    /// Zoom the 3D scene under the pointer for a scroll of `delta` steps; `delta[1] > 0` zooms in.
    pub fn on_scroll(&mut self, graph: &mut SceneGraph, pos_px: [f64; 2], delta: [f64; 2]) -> InteractionUpdate {
        if delta[1].abs() <= 1e-9 {
            return InteractionUpdate::None;
        }
        let Some(scene_id) = scene_3d_at(graph, pos_px) else {
            return InteractionUpdate::None;
        };
        let Some(scene) = graph.scenes.get_mut(&scene_id) else {
            return InteractionUpdate::None;
        };
        zoom_3d(scene, delta[1] as f32);
        camera_update(scene_id, scene)
    }
}

pub fn reset_3d_scenes(
    graph: &mut SceneGraph,
) -> Vec<(u64, [f32; 3], [f32; 3], [f32; 3], f32)> {
    let mut updates = Vec::new();
    for (&id, node) in &mut graph.scenes {
        if node.state.camera.is_3d {
            node.state.camera = node.initial_camera.clone();
            let c = &node.state.camera;
            updates.push((id, c.eyeposition, c.lookat, c.upvector, c.fov));
        }
    }
    if !updates.is_empty() {
        graph.revision += 1;
    }
    updates
}

fn orbit_or_pan_3d(scene: &mut SceneNode, button: u8, dx: f32, dy: f32) {
    let cam = &mut scene.state.camera;
    let eye = Vec3::from_array(cam.eyeposition);
    let lookat = Vec3::from_array(cam.lookat);
    let up = Vec3::from_array(cam.upvector).normalize_or_zero();
    let up = if up.length_squared() < 0.5 { Vec3::Z } else { up };
    let offset = eye - lookat;
    let dist = offset.length().max(1e-4);
    let dir = offset / dist;
    let right = up.cross(dir).normalize_or_zero();
    let right = if right.length_squared() < 0.5 { Vec3::X } else { right };
    let cam_up = dir.cross(right).normalize();

    if button == 0 {
        // Orbit around lookat (azimuth around world Z, elevation around camera right)
        let sens = 0.006;
        let yaw = -dx * sens;
        let pitch = -dy * sens;
        let rot_z = glam::Quat::from_axis_angle(Vec3::Z, yaw);
        let rot_r = glam::Quat::from_axis_angle(right, pitch);
        let new_dir = (rot_z * (rot_r * dir)).normalize();
        // Avoid gimbal lock at poles
        let final_dir = if new_dir.dot(Vec3::Z).abs() > 0.995 {
            (rot_z * dir).normalize()
        } else {
            new_dir
        };
        let new_eye = lookat + final_dir * dist;
        cam.eyeposition = new_eye.to_array();
    } else if button == 1 {
        let pan_scale = dist * 0.0015;
        let delta = (-right * dx + cam_up * dy) * pan_scale;
        cam.eyeposition = (eye + delta).to_array();
        cam.lookat = (lookat + delta).to_array();
    }
    update_3d_matrices(scene);
}

fn zoom_3d(scene: &mut SceneNode, delta_y: f32) {
    let cam = &mut scene.state.camera;
    let eye = Vec3::from_array(cam.eyeposition);
    let lookat = Vec3::from_array(cam.lookat);
    let offset = eye - lookat;
    let factor = (1.0 - 0.1 * delta_y).clamp(0.1, 10.0);
    let new_eye = lookat + offset * factor;
    cam.eyeposition = new_eye.to_array();
    update_3d_matrices(scene);
}

fn update_3d_matrices(scene: &mut SceneNode) {
    let cam = &mut scene.state.camera;
    let eye = Vec3::from_array(cam.eyeposition);
    let lookat = Vec3::from_array(cam.lookat);
    let up = Vec3::from_array(cam.upvector);
    let view = Mat4::look_at_rh(eye, lookat, up);
    let aspect = (scene.state.viewport[2] / scene.state.viewport[3].max(1.0)).max(0.01);
    let dist = (eye - lookat).length().max(1e-3);
    let near = (cam.near.max(dist * 0.01)).min(dist * 0.5);
    let far = cam.far.max(dist * 10.0);
    let fovy = cam.fov.to_radians();
    let proj = Mat4::perspective_rh_gl(fovy, aspect, near, far);
    let pv = proj * view;
    cam.view = view.to_cols_array();
    cam.projection = proj.to_cols_array();
    cam.projectionview = pv.to_cols_array();
}

#[cfg(test)]
mod tests {
    use super::*;
    use wgpu_makie_proto::{CameraState, LightState, SceneState};

    fn make_scene(id: u64, vp: [f32; 4], is_3d: bool) -> SceneState {
        SceneState {
            id,
            parent: None,
            viewport: vp,
            background: [1.0; 4],
            clear: true,
            visible: true,
            z: 0.0,
            scroll: [0.0; 2],
            scroll_area: None,
            camera: CameraState {
                view: Mat4::IDENTITY.to_cols_array(),
                projection: Mat4::IDENTITY.to_cols_array(),
                projectionview: Mat4::IDENTITY.to_cols_array(),
                eyeposition: [3.0, 3.0, 3.0],
                resolution: [vp[2], vp[3]],
                is_3d,
                lookat: [0.0, 0.0, 0.0],
                upvector: [0.0, 0.0, 1.0],
                fov: 45.0,
                near: 0.1,
                far: 100.0,
            },
            lights: LightState {
                ambient: [0.3; 3],
                dir_color: [0.8; 3],
                dir_direction: [1.0, 1.0, 1.0],
                camera_relative: true,
                dir_lights: vec![],
                point_lights: vec![],
            },
        }
    }

    #[test]
    fn a_3d_scene_orbits_zooms_and_resets_in_the_viewer() {
        let mut graph = SceneGraph::default();
        graph.apply(wgpu_makie_proto::ServerMessage::UpsertScene {
            scene: make_scene(1, [0.0, 0.0, 400.0, 300.0], true),
        });
        let start = graph.scenes[&1].state.camera.eyeposition;
        let mut ctrl = CameraController::default();

        ctrl.on_pointer_down(&mut graph, [200.0, 150.0], 0, 0);
        let upd = ctrl.on_pointer_move(&mut graph, [240.0, 150.0]);
        assert!(matches!(upd, InteractionUpdate::Camera3D(1, ..)));
        ctrl.on_pointer_up(&mut graph, [240.0, 150.0]);
        assert_ne!(graph.scenes[&1].state.camera.eyeposition, start);

        let before = graph.scenes[&1].state.camera.eyeposition;
        assert!(matches!(ctrl.on_scroll(&mut graph, [200.0, 150.0], [0.0, 1.0]), InteractionUpdate::Camera3D(1, ..)));
        assert_ne!(graph.scenes[&1].state.camera.eyeposition, before);

        ctrl.on_pointer_down(&mut graph, [200.0, 150.0], 0, 0b0010);
        assert_eq!(graph.scenes[&1].state.camera.eyeposition, start);

        // Outside any 3D scene, the viewer leaves the pointer to Julia.
        assert!(matches!(ctrl.on_scroll(&mut graph, [500.0, 500.0], [0.0, 1.0]), InteractionUpdate::None));
    }

    #[test]
    fn an_inset_on_top_of_a_legend_hides_it() {
        let mut graph = SceneGraph::default();
        graph.apply(wgpu_makie_proto::ServerMessage::UpsertLayoutMeta {
            layout: wgpu_makie_proto::LayoutMeta {
                figure_size: [500.0, 500.0],
                blocks: vec![
                    wgpu_makie_proto::LayoutBlockMeta {
                        block_id: 1,
                        kind: LayoutBlockKind::Legend,
                        bbox_px: [300.0, 200.0, 100.0, 80.0],
                        parent_id: None,
                        scene_id: None,
                        is_vertical: true,
                        movable: true,
                    },
                    wgpu_makie_proto::LayoutBlockMeta {
                        block_id: 2,
                        kind: LayoutBlockKind::Inset,
                        bbox_px: [290.0, 190.0, 120.0, 100.0],
                        parent_id: Some(10),
                        scene_id: None,
                        is_vertical: false,
                        movable: true,
                    },
                ],
                splits: vec![],
            },
        });
        assert!(!point_inside_legend(&graph, [340.0, 230.0]));
    }
}
