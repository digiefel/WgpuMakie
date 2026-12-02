//! 2D AxisGestures-compatible camera/zoom/pan and 3D orbit/pan/zoom controller.

use crate::scene::{SceneGraph, SceneNode};
use glam::{Mat4, Vec3};
use wgpu_makie_proto::{AxisInteractions, AxisMeta, AxisScale, LayoutBlockKind, Scroll};

/// The share of an axis that one step of a scroll zooms out of.
pub const ZOOM_PER_STEP: f64 = 0.1;
/// The pixels of a touchpad scroll that make one step of `CameraController::on_scroll`.
pub const PIXELS_PER_STEP: f64 = 40.0;
const MIN_RECT_PX: f64 = 5.0;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum GestureKind {
    Pan,
    RectangleZoom,
}

impl GestureKind {
    /// Whether the gesture can change x and y.
    fn directions(self, interactions: &AxisInteractions) -> [bool; 2] {
        match self {
            GestureKind::Pan => interactions.pan,
            GestureKind::RectangleZoom => interactions.rectangle_zoom,
        }
    }
}

#[derive(Debug, Clone)]
pub struct ActiveGesture {
    pub kind: GestureKind,
    pub button: u8,
    pub axis_ids: Vec<u64>,
    pub dims: [bool; 2],
    pub start_px: [f64; 2],
    pub last_px: [f64; 2],
    pub scene_viewport: [f32; 4],
}

#[derive(Debug, Clone)]
pub struct Active3DGesture {
    pub button: u8,
    pub scene_id: u64,
    pub last_px: [f64; 2],
}

#[derive(Debug, Clone)]
pub enum InteractionUpdate {
    None,
    AxisLimits(Vec<(u64, [f64; 4])>),
    /// The limits of axes that went back to their automatic limits.
    AxisReset(Vec<(u64, [f64; 4])>),
    Camera3D(u64, [f32; 3], [f32; 3], [f32; 3], f32),
}

#[derive(Debug, Default)]
pub struct CameraController {
    pub gesture_2d: Option<ActiveGesture>,
    pub gesture_3d: Option<Active3DGesture>,
    pub overlay_rect_px: Option<[f32; 4]>,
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

fn axis_strip_rect(axis: &AxisMeta, viewport: [f32; 4], dim: usize) -> [f32; 4] {
    let [x, y, w, h] = viewport;
    let [left, right, bottom, top] = axis.protrusions;
    if dim == 0 {
        if axis.xaxis_top {
            [x, y + h, w, top]
        } else {
            [x, y - bottom, w, bottom]
        }
    } else if axis.yaxis_right {
        [x + w, y, right, h]
    } else {
        [x - left, y, left, h]
    }
}

fn axis_fraction(axis: &AxisMeta, viewport: [f32; 4], dim: usize, pos_px: [f64; 2]) -> f64 {
    let origin = viewport[dim] as f64;
    let width = (viewport[dim + 2] as f64).max(1.0);
    let val = (pos_px[dim] - origin) / width;
    let reversed = if dim == 0 { axis.xreversed } else { axis.yreversed };
    if reversed { 1.0 - val } else { val }
}

fn apply_axis_window(axis: &AxisMeta, windows: [[f64; 2]; 2]) -> Option<[f64; 4]> {
    let scales = [axis.xscale, axis.yscale];
    let mut out = [0.0f64; 4];
    for dim in 0..2 {
        let lo = apply_scale(axis.limits[dim], scales[dim]);
        let hi = apply_scale(axis.limits[dim + 2], scales[dim]);
        if !lo.is_finite() || !hi.is_finite() {
            return None;
        }
        let span = hi - lo;
        let new_lo = inverse_scale(lo + windows[dim][0] * span, scales[dim]);
        let new_hi = inverse_scale(lo + windows[dim][1] * span, scales[dim]);
        if !new_lo.is_finite() || !new_hi.is_finite() || (new_hi - new_lo).abs() <= 1e-15 {
            return None;
        }
        out[dim] = new_lo;
        out[dim + 2] = new_hi;
    }
    Some(out)
}

fn zoomed_window(center: f64, share: f64) -> [f64; 2] {
    [center * (1.0 - share), center + (1.0 - center) * share]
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
    /// Clear any active 2D/3D camera gesture and zoom marquee overlay.
    pub fn cancel(&mut self) {
        self.gesture_2d = None;
        self.gesture_3d = None;
        self.overlay_rect_px = None;
    }

    /// Reset the 2D axis (or 3D scene) containing `pos_px` back to its initial bounds/camera.
    pub fn reset_at(&mut self, graph: &mut SceneGraph, pos_px: [f64; 2]) -> InteractionUpdate {
        let mut hit_with_area: Vec<(f32, u64)> = graph
            .axes
            .values()
            .filter_map(|ax| {
                let s = graph.scenes.get(&ax.data_scene_id)?;
                if s.state.visible && inside_rect(pos_px, s.state.viewport) {
                    Some((s.state.viewport[2] * s.state.viewport[3], ax.axis_id))
                } else {
                    None
                }
            })
            .collect();
        let min_area = hit_with_area
            .iter()
            .map(|(a, _)| *a)
            .fold(f32::INFINITY, f32::min);
        let mut hit_axes: Vec<u64> = hit_with_area
            .drain(..)
            .filter(|(a, _)| *a <= min_area * 1.05 + 1.0)
            .map(|(_, id)| id)
            .collect();
        hit_axes.sort_unstable();

        if hit_axes.is_empty() {
            'outer: for ax in graph.axes.values() {
                let Some(scene) = graph.scenes.get(&ax.data_scene_id) else {
                    continue;
                };
                if !scene.state.visible {
                    continue;
                }
                for d in 0..2 {
                    if inside_rect(pos_px, axis_strip_rect(ax, scene.state.viewport, d)) {
                        hit_axes.push(ax.axis_id);
                        break 'outer;
                    }
                }
            }
        }

        hit_axes.retain(|id| graph.axes[id].interactions.reset);
        if !hit_axes.is_empty() {
            let updates = reset_axes(graph, &hit_axes);
            return if updates.is_empty() {
                InteractionUpdate::None
            } else {
                InteractionUpdate::AxisReset(updates)
            };
        }

        let mut hit_3d: Option<u64> = None;
        for &sid in &graph.scene_order {
            if let Some(s) = graph.scenes.get(&sid) {
                if s.state.visible && s.state.camera.is_3d && inside_rect(pos_px, s.state.viewport) {
                    hit_3d = Some(sid);
                }
            }
        }
        if let Some(scene_id) = hit_3d {
            if let Some(node) = graph.scenes.get_mut(&scene_id) {
                node.state.camera = node.initial_camera.clone();
                let c = node.state.camera.clone();
                graph.revision += 1;
                return InteractionUpdate::Camera3D(
                    scene_id,
                    c.eyeposition,
                    c.lookat,
                    c.upvector,
                    c.fov,
                );
            }
        }
        InteractionUpdate::None
    }

    /// Handle pointer press (`button`: 0=left, 1=right, 2=middle), `pos_px` in Makie bottom-left pixels.
    /// `modifiers`: bit 0 = Shift, bit 1 = Ctrl/Cmd, bit 2 = Alt, bit 3 = X key, bit 4 = Y key.
    pub fn on_pointer_down(
        &mut self,
        graph: &mut SceneGraph,
        pos_px: [f64; 2],
        button: u8,
        modifiers: u8,
    ) -> InteractionUpdate {
        let ctrl = (modifiers & 0b0010) != 0;
        if ctrl && button == 0 {
            let update = self.reset_at(graph, pos_px);
            if !matches!(update, InteractionUpdate::None) {
                return update;
            }
        }
        let hold_x = (modifiers & 0b01000) != 0;
        let hold_y = (modifiers & 0b10000) != 0;
        let free_dims = match (hold_x, hold_y) {
            (true, false) => [true, false],
            (false, true) => [false, true],
            _ => [true, true],
        };

        // Check 2D axes first; prefer smallest-area containing axis (insets on top), keeping coincident overlaid axes together.
        let mut hit_with_area: Vec<(f32, u64)> = graph
            .axes
            .values()
            .filter_map(|ax| {
                let s = graph.scenes.get(&ax.data_scene_id)?;
                if s.state.visible && inside_rect(pos_px, s.state.viewport) {
                    Some((s.state.viewport[2] * s.state.viewport[3], ax.axis_id))
                } else {
                    None
                }
            })
            .collect();
        let min_area = hit_with_area
            .iter()
            .map(|(a, _)| *a)
            .fold(f32::INFINITY, f32::min);
        let mut hit_axes: Vec<u64> = hit_with_area
            .drain(..)
            .filter(|(a, _)| *a <= min_area * 1.05 + 1.0)
            .map(|(_, id)| id)
            .collect();
        hit_axes.sort_unstable();

        let mut dims = free_dims;
        let mut on_strip = false;
        if hit_axes.is_empty() {
            'outer: for ax in graph.axes.values() {
                let Some(scene) = graph.scenes.get(&ax.data_scene_id) else {
                    continue;
                };
                if !scene.state.visible {
                    continue;
                }
                for d in 0..2 {
                    if inside_rect(pos_px, axis_strip_rect(ax, scene.state.viewport, d)) {
                        hit_axes.push(ax.axis_id);
                        dims = [d == 0, d == 1];
                        on_strip = true;
                        break 'outer;
                    }
                }
            }
        }

        if !hit_axes.is_empty() {
            let interactions = graph.axes[&hit_axes[0]].interactions;
            let kind = if button == 0 && !on_strip && interactions.rectangle_zoom != [false; 2] {
                GestureKind::RectangleZoom
            } else if button == interactions.pan_button || (button == 0 && on_strip) {
                GestureKind::Pan
            } else {
                return InteractionUpdate::None;
            };
            // The gesture moves the axes that it can change, each in the directions that it allows.
            let can_change = |id: &u64, d: usize| dims[d] && kind.directions(&graph.axes[id].interactions)[d];
            hit_axes.retain(|id| can_change(id, 0) || can_change(id, 1));
            if hit_axes.is_empty() {
                return InteractionUpdate::None;
            }
            let dims = [0, 1].map(|d| hit_axes.iter().any(|id| can_change(id, d)));
            let vp = graph
                .axes
                .get(&hit_axes[0])
                .and_then(|ax| graph.scenes.get(&ax.data_scene_id))
                .map(|s| s.state.viewport)
                .unwrap_or([0.0; 4]);
            self.gesture_2d = Some(ActiveGesture {
                kind,
                button,
                axis_ids: hit_axes,
                dims,
                start_px: pos_px,
                last_px: pos_px,
                scene_viewport: vp,
            });
            return InteractionUpdate::None;
        }

        // Check 3D scenes (topmost visible 3D scene containing pointer).
        let mut hit_3d: Option<u64> = None;
        for &sid in &graph.scene_order {
            if let Some(s) = graph.scenes.get(&sid) {
                if s.state.visible && s.state.camera.is_3d && inside_rect(pos_px, s.state.viewport) {
                    hit_3d = Some(sid);
                }
            }
        }
        if let Some(scene_id) = hit_3d {
            self.gesture_3d = Some(Active3DGesture {
                button,
                scene_id,
                last_px: pos_px,
            });
        }
        InteractionUpdate::None
    }

    pub fn on_pointer_move(&mut self, graph: &mut SceneGraph, pos_px: [f64; 2]) -> InteractionUpdate {
        if let Some(mut g) = self.gesture_2d.take() {
            let result = match g.kind {
                GestureKind::Pan => {
                    let updates = reframe_axes(graph, &g.axis_ids, |ax, vp| {
                        let mut w = [[0.0, 1.0]; 2];
                        for d in 0..2 {
                            if g.dims[d] && ax.interactions.pan[d] {
                                let moved = axis_fraction(ax, vp, d, pos_px)
                                    - axis_fraction(ax, vp, d, g.last_px);
                                w[d] = [-moved, 1.0 - moved];
                            }
                        }
                        w
                    });
                    if updates.is_empty() {
                        InteractionUpdate::None
                    } else {
                        InteractionUpdate::AxisLimits(updates)
                    }
                }
                GestureKind::RectangleZoom => {
                    let vp = g.scene_viewport;
                    let x0 = if g.dims[0] {
                        g.start_px[0].clamp(vp[0] as f64, (vp[0] + vp[2]) as f64)
                    } else {
                        vp[0] as f64
                    };
                    let x1 = if g.dims[0] {
                        pos_px[0].clamp(vp[0] as f64, (vp[0] + vp[2]) as f64)
                    } else {
                        (vp[0] + vp[2]) as f64
                    };
                    let y0 = if g.dims[1] {
                        g.start_px[1].clamp(vp[1] as f64, (vp[1] + vp[3]) as f64)
                    } else {
                        vp[1] as f64
                    };
                    let y1 = if g.dims[1] {
                        pos_px[1].clamp(vp[1] as f64, (vp[1] + vp[3]) as f64)
                    } else {
                        (vp[1] + vp[3]) as f64
                    };
                    self.overlay_rect_px = Some([
                        x0.min(x1) as f32,
                        y0.min(y1) as f32,
                        (x1 - x0).abs() as f32,
                        (y1 - y0).abs() as f32,
                    ]);
                    InteractionUpdate::None
                }
            };
            g.last_px = pos_px;
            self.gesture_2d = Some(g);
            return result;
        }

        if let Some(mut g) = self.gesture_3d.take() {
            let dx = (pos_px[0] - g.last_px[0]) as f32;
            let dy = (pos_px[1] - g.last_px[1]) as f32;
            g.last_px = pos_px;
            let out = if let Some(scene) = graph.scenes.get_mut(&g.scene_id) {
                orbit_or_pan_3d(scene, g.button, dx, dy);
                let c = &scene.state.camera;
                InteractionUpdate::Camera3D(g.scene_id, c.eyeposition, c.lookat, c.upvector, c.fov)
            } else {
                InteractionUpdate::None
            };
            self.gesture_3d = Some(g);
            return out;
        }

        InteractionUpdate::None
    }

    pub fn on_pointer_up(&mut self, graph: &mut SceneGraph, pos_px: [f64; 2]) -> InteractionUpdate {
        self.gesture_3d = None;
        self.overlay_rect_px = None;
        let Some(g) = self.gesture_2d.take() else {
            return InteractionUpdate::None;
        };
        if g.kind == GestureKind::RectangleZoom {
            let valid = (0..2).all(|d| {
                !g.dims[d] || (pos_px[d] - g.start_px[d]).abs() >= MIN_RECT_PX
            });
            if valid {
                let updates = reframe_axes(graph, &g.axis_ids, |ax, vp| {
                    let mut w = [[0.0, 1.0]; 2];
                    for d in 0..2 {
                        if g.dims[d] && ax.interactions.rectangle_zoom[d] {
                            let f0 = axis_fraction(ax, vp, d, g.start_px).clamp(0.0, 1.0);
                            let f1 = axis_fraction(ax, vp, d, pos_px).clamp(0.0, 1.0);
                            w[d] = [f0.min(f1), f0.max(f1)];
                        }
                    }
                    w
                });
                if !updates.is_empty() {
                    return InteractionUpdate::AxisLimits(updates);
                }
            }
        }
        InteractionUpdate::None
    }

    /// Zoom or pan the axis under the pointer for a scroll of `delta` steps, as `graph.scroll`
    /// says. A step is one notch of a mouse wheel, or `PIXELS_PER_STEP` pixels of a touchpad.
    /// `delta[0] > 0` scrolls right and `delta[1] > 0` scrolls up, which zooms in. A scroll with
    /// Ctrl or Cmd held always zooms: browsers send a pinch on a touchpad this way. `modifiers` is
    /// as in `on_pointer_down`. A 3D scene always zooms.
    pub fn on_scroll(
        &mut self,
        graph: &mut SceneGraph,
        pos_px: [f64; 2],
        delta: [f64; 2],
        modifiers: u8,
    ) -> InteractionUpdate {
        let zoom = graph.scroll == Scroll::Zoom || (modifiers & 0b0010) != 0;
        if (zoom && delta[1].abs() <= 1e-9) || (delta[0].abs() <= 1e-9 && delta[1].abs() <= 1e-9) {
            return InteractionUpdate::None;
        }
        let delta_y = delta[1];
        let hold_x = (modifiers & 0b01000) != 0;
        let hold_y = (modifiers & 0b10000) != 0;
        let free_dims = match (hold_x, hold_y) {
            (true, false) => [true, false],
            (false, true) => [false, true],
            _ => [true, true],
        };

        let mut hit_with_area: Vec<(f32, u64)> = graph
            .axes
            .values()
            .filter_map(|ax| {
                let s = graph.scenes.get(&ax.data_scene_id)?;
                if s.state.visible && inside_rect(pos_px, s.state.viewport) {
                    Some((s.state.viewport[2] * s.state.viewport[3], ax.axis_id))
                } else {
                    None
                }
            })
            .collect();
        let min_area = hit_with_area
            .iter()
            .map(|(a, _)| *a)
            .fold(f32::INFINITY, f32::min);
        let mut hit_axes: Vec<u64> = hit_with_area
            .drain(..)
            .filter(|(a, _)| *a <= min_area * 1.05 + 1.0)
            .map(|(_, id)| id)
            .collect();
        hit_axes.sort_unstable();

        let mut dims = free_dims;
        if hit_axes.is_empty() {
            'outer: for ax in graph.axes.values() {
                let Some(scene) = graph.scenes.get(&ax.data_scene_id) else {
                    continue;
                };
                if !scene.state.visible {
                    continue;
                }
                for d in 0..2 {
                    if inside_rect(pos_px, axis_strip_rect(ax, scene.state.viewport, d)) {
                        hit_axes.push(ax.axis_id);
                        dims = [d == 0, d == 1];
                        break 'outer;
                    }
                }
            }
        }

        // The directions in which the scroll can change an axis.
        let allowed = |ax: &AxisMeta| if zoom { ax.interactions.scroll_zoom } else { ax.interactions.pan };
        hit_axes.retain(|id| (0..2).any(|d| dims[d] && allowed(&graph.axes[id])[d]));
        if !hit_axes.is_empty() {
            let share = (1.0 - ZOOM_PER_STEP).powf(delta_y);
            let updates = reframe_axes(graph, &hit_axes, |ax, vp| {
                let mut w = [[0.0, 1.0]; 2];
                for d in 0..2 {
                    if dims[d] && allowed(ax)[d] {
                        w[d] = if zoom {
                            zoomed_window(axis_fraction(ax, vp, d, pos_px), share)
                        } else {
                            // The share of the axis that the scroll moves past.
                            let reversed = if d == 0 { ax.xreversed } else { ax.yreversed };
                            let moved = PIXELS_PER_STEP * delta[d] / (vp[d + 2] as f64).max(1.0);
                            let moved = if reversed { -moved } else { moved };
                            [moved, 1.0 + moved]
                        };
                    }
                }
                w
            });
            return if updates.is_empty() {
                InteractionUpdate::None
            } else {
                InteractionUpdate::AxisLimits(updates)
            };
        }

        // 3D scroll zoom
        let mut hit_3d: Option<u64> = None;
        for &sid in &graph.scene_order {
            if let Some(s) = graph.scenes.get(&sid) {
                if s.state.visible && s.state.camera.is_3d && inside_rect(pos_px, s.state.viewport) {
                    hit_3d = Some(sid);
                }
            }
        }
        if let Some(scene_id) = hit_3d {
            if let Some(scene) = graph.scenes.get_mut(&scene_id) {
                zoom_3d(scene, delta_y as f32);
                let c = &scene.state.camera;
                return InteractionUpdate::Camera3D(
                    scene_id,
                    c.eyeposition,
                    c.lookat,
                    c.upvector,
                    c.fov,
                );
            }
        }
        InteractionUpdate::None
    }
}

fn reframe_axes<F>(graph: &mut SceneGraph, target_ids: &[u64], f: F) -> Vec<(u64, [f64; 4])>
where
    F: Fn(&AxisMeta, [f32; 4]) -> [[f64; 2]; 2],
{
    let mut computed: Vec<(u64, [f64; 4])> = Vec::new();
    for &id in target_ids {
        let Some(ax) = graph.axes.get(&id) else {
            continue;
        };
        let Some(scene) = graph.scenes.get(&ax.data_scene_id) else {
            continue;
        };
        let windows = f(ax, scene.state.viewport);
        if let Some(lims) = apply_axis_window(ax, windows) {
            computed.push((id, lims));
        }
    }

    let mut all_updates = Vec::new();
    for (id, lims) in computed {
        let (linked_x, linked_y, data_scene_id) = {
            let ax = graph.axes.get_mut(&id).unwrap();
            ax.limits = lims;
            (ax.linked_x.clone(), ax.linked_y.clone(), ax.data_scene_id)
        };
        if let Some(scene) = graph.scenes.get_mut(&data_scene_id) {
            let ax = &graph.axes[&id];
            recompute_2d_axis_camera(ax, scene);
        }
        all_updates.push((id, lims));
        for lx in linked_x {
            if let Some(lax) = graph.axes.get_mut(&lx) {
                lax.limits[0] = lims[0];
                lax.limits[2] = lims[2];
                let dsid = lax.data_scene_id;
                let updated = lax.limits;
                if let Some(scene) = graph.scenes.get_mut(&dsid) {
                    recompute_2d_axis_camera(&graph.axes[&lx], scene);
                }
                all_updates.push((lx, updated));
            }
        }
        for ly in linked_y {
            if let Some(lax) = graph.axes.get_mut(&ly) {
                lax.limits[1] = lims[1];
                lax.limits[3] = lims[3];
                let dsid = lax.data_scene_id;
                let updated = lax.limits;
                if let Some(scene) = graph.scenes.get_mut(&dsid) {
                    recompute_2d_axis_camera(&graph.axes[&ly], scene);
                }
                all_updates.push((ly, updated));
            }
        }
    }
    graph.revision += 1;
    all_updates
}

pub fn reset_axes(graph: &mut SceneGraph, target_ids: &[u64]) -> Vec<(u64, [f64; 4])> {
    let mut updates = Vec::new();
    let mut reset_roots = Vec::new();
    for &id in target_ids {
        if let Some(ax) = graph.axes.get_mut(&id) {
            ax.limits = ax.reset_limits;
            let dsid = ax.data_scene_id;
            let lims = ax.limits;
            let lx = ax.linked_x.clone();
            let ly = ax.linked_y.clone();
            if let Some(scene) = graph.scenes.get_mut(&dsid) {
                recompute_2d_axis_camera(ax, scene);
            }
            updates.push((id, lims));
            reset_roots.push((lims, lx, ly));
        }
    }
    for (lims, linked_x, linked_y) in reset_roots {
        for lx in linked_x {
            if !target_ids.contains(&lx) {
                if let Some(lax) = graph.axes.get_mut(&lx) {
                    lax.limits[0] = lims[0];
                    lax.limits[2] = lims[2];
                    let dsid = lax.data_scene_id;
                    let updated = lax.limits;
                    if let Some(scene) = graph.scenes.get_mut(&dsid) {
                        recompute_2d_axis_camera(&graph.axes[&lx], scene);
                    }
                    updates.push((lx, updated));
                }
            }
        }
        for ly in linked_y {
            if !target_ids.contains(&ly) {
                if let Some(lax) = graph.axes.get_mut(&ly) {
                    lax.limits[1] = lims[1];
                    lax.limits[3] = lims[3];
                    let dsid = lax.data_scene_id;
                    let updated = lax.limits;
                    if let Some(scene) = graph.scenes.get_mut(&dsid) {
                        recompute_2d_axis_camera(&graph.axes[&ly], scene);
                    }
                    updates.push((ly, updated));
                }
            }
        }
    }
    if !updates.is_empty() {
        graph.revision += 1;
    }
    updates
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
    fn axis_gestures_overlap_strip_and_linked() {
        let mut graph = SceneGraph::default();
        graph.apply(wgpu_makie_proto::ServerMessage::UpsertScene {
            scene: make_scene(1, [50.0, 50.0, 400.0, 300.0], false),
        });
        graph.apply(wgpu_makie_proto::ServerMessage::UpsertScene {
            scene: make_scene(2, [50.0, 400.0, 400.0, 300.0], false),
        });
        graph.apply(wgpu_makie_proto::ServerMessage::UpsertAxisMeta {
            axis: AxisMeta {
                axis_id: 10,
                data_scene_id: 1,
                block_scene_id: 1,
                limits: [0.0, 0.0, 10.0, 10.0],
                reset_limits: [0.0, 0.0, 10.0, 10.0],
                xscale: AxisScale::Linear,
                yscale: AxisScale::Linear,
                xreversed: false,
                yreversed: false,
                rescaling: Default::default(),
                protrusions: [40.0, 10.0, 40.0, 10.0],
                xaxis_top: false,
                yaxis_right: false,
                linked_x: vec![20],
                linked_y: vec![],
                makie_tick_plot_ids: vec![],
                custom_xticks: false,
                custom_yticks: false,
                xlabel: "x".into(),
                ylabel: "y".into(),
                title: "".into(),
                decorations: Default::default(),
                interactions: Default::default(),
            },
        });
        graph.apply(wgpu_makie_proto::ServerMessage::UpsertAxisMeta {
            axis: AxisMeta {
                axis_id: 20,
                data_scene_id: 2,
                block_scene_id: 2,
                limits: [0.0, 0.0, 10.0, 100.0],
                reset_limits: [0.0, 0.0, 10.0, 100.0],
                xscale: AxisScale::Linear,
                yscale: AxisScale::Log10,
                xreversed: false,
                yreversed: false,
                rescaling: Default::default(),
                protrusions: [40.0, 10.0, 40.0, 10.0],
                xaxis_top: false,
                yaxis_right: false,
                linked_x: vec![10],
                linked_y: vec![],
                makie_tick_plot_ids: vec![],
                custom_xticks: false,
                custom_yticks: false,
                xlabel: "x".into(),
                ylabel: "y2".into(),
                title: "".into(),
                decorations: Default::default(),
                interactions: Default::default(),
            },
        });

        let mut ctrl = CameraController::default();
        // Scroll inside axis 10 plot area -> zooms both X and Y on 10, and X on linked 20
        let upd = ctrl.on_scroll(&mut graph, [250.0, 200.0], [0.0, 1.0], 0);
        match upd {
            InteractionUpdate::AxisLimits(list) => assert_eq!(list.len(), 2),
            _ => panic!("expected AxisLimits"),
        }
        assert!(graph.axes[&10].limits[0] > 0.0);
        assert_eq!(graph.axes[&20].limits[0], graph.axes[&10].limits[0]);
        assert_eq!(graph.axes[&20].limits[2], graph.axes[&10].limits[2]);

        // Scroll on axis 10's bottom tick strip -> only X changes, Y unchanged
        let y_before = [graph.axes[&10].limits[1], graph.axes[&10].limits[3]];
        ctrl.on_scroll(&mut graph, [250.0, 25.0], [0.0, 1.0], 0);
        assert_eq!([graph.axes[&10].limits[1], graph.axes[&10].limits[3]], y_before);

        // Ctrl+left click inside axis 10 resets limits
        ctrl.on_pointer_down(&mut graph, [250.0, 200.0], 0, 0b0010);
        assert_eq!(graph.axes[&10].limits, [0.0, 0.0, 10.0, 10.0]);

        // Cancel clears active marquee zoom cleanly
        ctrl.on_pointer_down(&mut graph, [100.0, 100.0], 0, 0);
        ctrl.on_pointer_move(&mut graph, [220.0, 180.0]);
        assert!(ctrl.overlay_rect_px.is_some());
        ctrl.cancel();
        assert!(ctrl.gesture_2d.is_none());
        assert!(ctrl.overlay_rect_px.is_none());

        // Topmost inset overlapping a legend blocks legend hit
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
