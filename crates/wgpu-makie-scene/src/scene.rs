//! Retained scene graph, coordinate space transforms, and incremental updates.

use crate::decimate::{LineLod, ScatterLod};
use glam::{Mat3, Mat4, Vec3};
use std::collections::HashMap;
use wgpu_makie_proto::{
    AxisMeta, CameraState, CoordSpace, GlyphAtlasPatch, GlyphMetric, LayoutBlockKind, LayoutMeta,
    PlotPayload, PrimitiveKind, SceneState, ScrollState, ServerMessage, TypedBuffer,
};

#[derive(Debug, Clone)]
pub struct SceneNode {
    /// The scene as Julia sent it, but with the viewport where the scene is drawn: moved by its own
    /// `scroll` and by that of each scene that contains it.
    pub state: SceneState,
    /// The viewport that Julia sent.
    sent_viewport: [f32; 4],
    /// How far up Julia sent the scene scrolled.
    sent_scroll: f32,
    /// How far the user has scrolled the scene down, in points, if they can scroll it.
    scrolled: f64,
    /// The part of the viewport that shows. The contents of a scene that scrolls show only inside
    /// the scene that contains it.
    pub shown: [f32; 4],
    pub initial_camera: CameraState,
    pub revision: u64,
    pub insert_order: u64,
}

#[derive(Debug, Clone)]
pub struct PlotEntry {
    pub payload: PlotPayload,
    pub line_lod: Option<LineLod>,
    pub scatter_lod: Option<ScatterLod>,
    pub revision: u64,
}

/// How far Makie must raise a scene to draw it over every block. The blocks arrange their own parts
/// within 100 of z = 0: the background of an axis is at -100 and the entries of a legend are at 10.
const OVERLAY_RAISE: f32 = 100.0;

#[derive(Debug, Default)]
pub struct SceneGraph {
    pub title: String,
    pub size: [u32; 2],
    pub px_per_unit: f32,
    pub editor_visible: bool,
    pub toolbar_hidden: bool,
    pub acked_interaction_seq: u64,
    pub local_cam3d_seq: HashMap<u64, u64>,
    pub scenes: HashMap<u64, SceneNode>,
    pub scene_order: Vec<u64>,
    pub next_scene_order: u64,
    pub axes: HashMap<u64, AxisMeta>,
    pub layout: Option<LayoutMeta>,
    pub plots: HashMap<u64, PlotEntry>,
    pub plot_order: Vec<u64>,
    pub atlas_size: [u32; 2],
    pub pending_atlas_patches: Vec<GlyphAtlasPatch>,
    pub glyph_metrics: HashMap<u32, GlyphMetric>,
    pub revision: u64,
}

/// `points` rounded to whole pixels, which keeps a text sharp while it moves.
fn to_pixel(points: f64, px_per_unit: f32) -> f32 {
    let scale = if px_per_unit > 0.0 { px_per_unit as f64 } else { 1.0 };
    ((points * scale).round() / scale) as f32
}

impl SceneGraph {
    /// Return `true` when `scene_id` uses a 3D camera (`Camera3D` or `Axis3`).
    pub fn is_3d_scene(&self, scene_id: u64) -> bool {
        if self
            .scenes
            .get(&scene_id)
            .is_some_and(|s| s.state.camera.is_3d)
        {
            return true;
        }
        self.layout.as_ref().is_some_and(|l| {
            l.blocks
                .iter()
                .any(|b| b.kind == LayoutBlockKind::Axis3 && b.scene_id == Some(scene_id))
        })
    }

    pub fn apply(&mut self, msg: ServerMessage) {
        match msg {
            ServerMessage::Hello {
                title,
                size,
                px_per_unit,
                ..
            } => {
                // A new figure starts. The glyph atlas stays: Makie keeps one for all figures.
                *self = SceneGraph {
                    title,
                    size,
                    px_per_unit: px_per_unit.max(0.5),
                    editor_visible: self.editor_visible,
                    toolbar_hidden: self.toolbar_hidden,
                    atlas_size: self.atlas_size,
                    pending_atlas_patches: std::mem::take(&mut self.pending_atlas_patches),
                    glyph_metrics: std::mem::take(&mut self.glyph_metrics),
                    revision: self.revision + 1,
                    ..Default::default()
                };
            }
            ServerMessage::Batch { messages } => {
                for m in messages {
                    self.apply(m);
                }
            }
            ServerMessage::UpsertScene { mut scene } => {
                let id = scene.id;
                // A 3D camera that the viewer moved keeps its place until Julia has seen the move.
                let cam_locked = self
                    .local_cam3d_seq
                    .get(&id)
                    .is_some_and(|&s| s > self.acked_interaction_seq);
                let rev = self.revision + 1;
                self.revision = rev;
                let sent_viewport = scene.viewport;
                let sent_scroll = scene.scroll[1];
                let scrolled = self.keep_scroll(&mut scene);
                let (parent, scroll) = (scene.parent, scene.scroll);
                // Julia can send the scenes of a resized window in any order, so the scenes inside
                // this one may be there already.
                let moved = match self.scenes.get(&id) {
                    Some(node) => {
                        node.state.scroll != scroll
                            || node.state.parent != parent
                            || node.sent_viewport != sent_viewport
                                && self.scenes.values().any(|s| s.state.parent == Some(id))
                    }
                    None => scroll != [0.0; 2],
                };
                if let Some(node) = self.scenes.get_mut(&id) {
                    let vp_changed = node.sent_viewport != sent_viewport;
                    if cam_locked {
                        scene.camera = node.state.camera.clone();
                        if vp_changed {
                            scene.camera.resolution = [scene.viewport[2], scene.viewport[3]];
                        }
                    }
                    node.state = scene;
                    node.sent_viewport = sent_viewport;
                    node.sent_scroll = sent_scroll;
                    node.scrolled = scrolled;
                    node.revision = rev;
                } else {
                    let initial_camera = scene.camera.clone();
                    let insert_order = self.next_scene_order;
                    self.next_scene_order += 1;
                    self.scenes.insert(
                        id,
                        SceneNode {
                            state: scene,
                            sent_viewport,
                            sent_scroll,
                            scrolled,
                            shown: sent_viewport,
                            initial_camera,
                            revision: rev,
                            insert_order,
                        },
                    );
                    self.rebuild_scene_order();
                }
                if moved {
                    self.place_scenes();
                } else {
                    self.place_scene(id);
                }
            }
            ServerMessage::RemoveScene { id } => {
                if self.scenes.remove(&id).is_some() {
                    self.rebuild_scene_order();
                    self.revision += 1;
                }
            }
            ServerMessage::UpsertAxisMeta { axis } => {
                let dsid = axis.data_scene_id;
                let aid = axis.axis_id;
                // A zoom can make Makie rescale the points. Julia then sends no camera.
                let rescaled = self.axes.get(&aid).is_some_and(|a| a.rescaling != axis.rescaling);
                self.axes.insert(aid, axis);
                if rescaled {
                    if let (Some(ax), Some(sc)) = (self.axes.get(&aid), self.scenes.get_mut(&dsid))
                    {
                        crate::camera::recompute_2d_axis_camera(ax, sc);
                    }
                }
                self.revision += 1;
            }
            ServerMessage::UpsertLayoutMeta { layout } => {
                self.layout = Some(layout);
                self.revision += 1;
            }
            ServerMessage::UpsertPlot { mut plot } => {
                let id = plot.id;
                let rev = self.revision + 1;
                self.revision = rev;
                let (line_lod, scatter_lod) = self
                    .plots
                    .get_mut(&id)
                    .and_then(|old| take_points(&mut plot.primitive, old))
                    .unwrap_or_else(|| build_lods(&plot.primitive));
                let z_order = plot.z_order;
                let old = self.plots.insert(
                    id,
                    PlotEntry {
                        payload: plot,
                        line_lod,
                        scatter_lod,
                        revision: rev,
                    },
                );
                if old.is_none_or(|old| old.payload.z_order != z_order) {
                    self.rebuild_plot_order();
                }
            }
            ServerMessage::UpdatePlotBuffer {
                id,
                field,
                offset_elems,
                total_elems,
                data,
            } => {
                if let Some(entry) = self.plots.get_mut(&id) {
                    if apply_buffer_patch(&mut entry.payload.primitive, &field, offset_elems, total_elems, data) {
                        let (ll, sl) = build_lods(&entry.payload.primitive);
                        entry.line_lod = ll;
                        entry.scatter_lod = sl;
                        self.revision += 1;
                        entry.revision = self.revision;
                    }
                }
            }
            ServerMessage::RemovePlot { id } => {
                if self.plots.remove(&id).is_some() {
                    self.rebuild_plot_order();
                    self.revision += 1;
                }
            }
            ServerMessage::UploadGlyphAtlas {
                atlas_size,
                patches,
                metrics,
            } => {
                self.atlas_size = atlas_size;
                self.pending_atlas_patches.extend(patches);
                for m in metrics {
                    self.glyph_metrics.insert(m.char_code, m);
                }
                self.revision += 1;
            }
            ServerMessage::SetEditorVisible { visible } => {
                self.editor_visible = visible;
            }
            ServerMessage::SetToolbarVisible { visible } => {
                self.toolbar_hidden = !visible;
            }
            ServerMessage::AckInteraction { seq } => {
                self.acked_interaction_seq = self.acked_interaction_seq.max(seq);
            }
            ServerMessage::RequestColorBuffer { .. }
            | ServerMessage::RequestSvg { .. }
            | ServerMessage::AddSvgFrame { .. }
            | ServerMessage::RequestPick { .. }
            | ServerMessage::SyncEditorState { .. }
            | ServerMessage::LayerClicked { .. }
            | ServerMessage::LayoutPreview { .. }
            | ServerMessage::CodeExportReply { .. }
            | ServerMessage::InspectorTooltipReply { .. }
            | ServerMessage::SyncTimelineState { .. }
            | ServerMessage::Close => {}
        }
    }

    /// The height of the figure, in points, as Julia laid it out last.
    pub fn root_height(&self) -> Option<f32> {
        let root = self.scenes.get(self.scene_order.first()?)?;
        Some(root.sent_viewport[3])
    }

    /// How far the user can scroll the scene `id` and how far they have, if they can scroll it.
    pub(crate) fn scroll_place(&self, id: u64) -> Option<(f64, ScrollState)> {
        let node = self.scenes.get(&id)?;
        node.state.scroll_area.map(|area| (node.scrolled, area))
    }

    /// The scene that the user scrolls with the pointer at `pos`: the one drawn last.
    pub(crate) fn scroll_scene_at(&self, pos: [f64; 2]) -> Option<u64> {
        self.scene_order.iter().rev().copied().find(|id| {
            self.scenes.get(id).is_some_and(|node| {
                let [x, y, w, h] = node.shown.map(f64::from);
                node.state.scroll_area.is_some_and(|area| !area.held)
                    && (x..x + w).contains(&pos[0])
                    && (y..y + h).contains(&pos[1])
            })
        })
    }

    /// The height of the window through which the user sees the contents of the scene `id`.
    pub(crate) fn scroll_height(&self, id: u64) -> f64 {
        let around = self.scenes.get(&id).and_then(|node| self.scenes.get(&node.state.parent?));
        around.map_or(1.0, |node| node.sent_viewport[3].max(1.0) as f64)
    }

    /// Scroll the scene `id` down to `scrolled` points. Returns whether it moved.
    pub(crate) fn scroll_to(&mut self, id: u64, scrolled: f64) -> bool {
        let Some(node) = self.scenes.get_mut(&id).filter(|node| node.scrolled != scrolled) else {
            return false;
        };
        let area = node.state.scroll_area.map_or(0.0, |area| area.scrolled as f64);
        node.state.scroll[1] = to_pixel(node.sent_scroll as f64 - area + scrolled, self.px_per_unit);
        node.scrolled = scrolled;
        self.revision += 1;
        self.place_scenes();
        true
    }

    /// Give a scene from Julia the place to which the user has scrolled it, unless the program has
    /// scrolled it since. Returns how far down that is.
    fn keep_scroll(&self, scene: &mut SceneState) -> f64 {
        let Some(new) = scene.scroll_area else {
            return 0.0;
        };
        let sent = new.scrolled as f64;
        let Some((scrolled, old)) = self.scroll_place(scene.id).filter(|(_, old)| old.version == new.version) else {
            return sent;
        };
        // Contents that became shorter end at the bottom of the window.
        let kept = if scrolled <= old.length as f64 { scrolled.min(new.length as f64) } else { scrolled };
        scene.scroll[1] = to_pixel(scene.scroll[1] as f64 - sent + kept, self.px_per_unit);
        kept
    }

    fn place_scenes(&mut self) {
        for id in self.scenes.keys().copied().collect::<Vec<_>>() {
            self.place_scene(id);
        }
    }

    /// Move the viewport of a scene by its `scroll` and by that of each scene that contains it, and
    /// cut the part that shows where a scene that scrolls ends.
    fn place_scene(&mut self, id: u64) {
        // From the outermost scene to this one.
        let mut path = Vec::new();
        let mut next = Some(id);
        while let Some(node) = next.and_then(|id| self.scenes.get(&id)) {
            path.push(node);
            next = node.state.parent;
        }
        let (mut x, mut y) = (0.0, 0.0);
        let mut around: Option<[f32; 4]> = None;
        let mut area = None;
        for node in path.into_iter().rev() {
            if node.state.scroll != [0.0; 2] || node.state.scroll_area.is_some() {
                area = match (area, around) {
                    (Some(a), Some(b)) => Some(intersection(a, b)),
                    (a, b) => a.or(b),
                };
            }
            x += node.state.scroll[0];
            y += node.state.scroll[1];
            let [vx, vy, w, h] = node.sent_viewport;
            around = Some([vx + x, vy + y, w, h]);
        }
        if let (Some(node), Some(viewport)) = (self.scenes.get_mut(&id), around) {
            node.state.viewport = viewport;
            node.shown = area.map_or(viewport, |area| intersection(viewport, area));
        }
    }

    fn rebuild_scene_order(&mut self) {
        let mut roots: Vec<u64> = self
            .scenes
            .values()
            .filter(|s| s.state.parent.is_none() || !self.scenes.contains_key(&s.state.parent.unwrap()))
            .map(|s| s.state.id)
            .collect();
        roots.sort_by_key(|id| self.scenes[id].insert_order);
        let mut order = Vec::with_capacity(self.scenes.len());
        fn visit(id: u64, scenes: &HashMap<u64, SceneNode>, out: &mut Vec<u64>) {
            out.push(id);
            let mut children: Vec<u64> = scenes
                .values()
                .filter(|s| s.state.parent == Some(id))
                .map(|s| s.state.id)
                .collect();
            children.sort_by_key(|cid| scenes[cid].insert_order);
            for c in children {
                visit(c, scenes, out);
            }
        }
        for r in roots {
            visit(r, &self.scenes, &mut order);
        }
        self.scene_order = order;
    }

    /// The scenes in the order in which they are drawn, in groups. The renderer clears depth before
    /// each group, so a plot covers every plot of the groups before it, whatever its own z is.
    ///
    /// The root scene is one group, and so is each of its children with everything inside it: a
    /// block of the figure. The white background of an inset axis is at z = -100, below its own
    /// plots, and still has to cover the axis behind it.
    ///
    /// When Makie raises a scene by more than `OVERLAY_RAISE`, that scene and everything inside it
    /// make a group of their own. Those groups come after all the blocks, the lowest first, so the
    /// open list of a menu covers the blocks made after the menu.
    pub fn scene_render_groups(&self) -> Vec<Vec<u64>> {
        // The scene that starts the group of `id`.
        let start = |mut id: u64| loop {
            let scene = &self.scenes[&id].state;
            let Some(parent) = scene.parent.and_then(|p| self.scenes.get(&p)) else {
                return id;
            };
            let parent = &parent.state;
            let in_root = parent.parent.map_or(true, |p| !self.scenes.contains_key(&p));
            if in_root || scene.z - parent.z > OVERLAY_RAISE {
                return id;
            }
            id = parent.id;
        };
        let mut groups: Vec<Vec<u64>> = Vec::new();
        let mut group_of: HashMap<u64, usize> = HashMap::new();
        for &id in self.scene_order.iter().filter(|id| self.scenes.contains_key(id)) {
            let i = *group_of.entry(start(id)).or_insert_with(|| {
                groups.push(Vec::new());
                groups.len() - 1
            });
            groups[i].push(id);
        }
        // The first scene of a group is the one that starts it. The sort keeps the order of equals.
        groups.sort_by(|a, b| {
            let height = |group: &Vec<u64>| {
                let z = self.scenes[&group[0]].state.z;
                if z > OVERLAY_RAISE { z } else { 0.0 }
            };
            height(a).total_cmp(&height(b))
        });
        groups
    }

    fn rebuild_plot_order(&mut self) {
        let mut ids: Vec<u64> = self.plots.keys().copied().collect();
        ids.sort_by_key(|id| {
            let p = &self.plots[id].payload;
            (p.z_order, *id)
        });
        self.plot_order = ids;
    }
}

/// The part of two rectangles, each `[x, y, width, height]`, that both contain.
fn intersection(a: [f32; 4], b: [f32; 4]) -> [f32; 4] {
    let (x, y) = (a[0].max(b[0]), a[1].max(b[1]));
    let width = (a[0] + a[2]).min(b[0] + b[2]) - x;
    let height = (a[1] + a[3]).min(b[1] + b[3]) - y;
    [x, y, width.max(0.0), height.max(0.0)]
}

fn positions_mut(primitive: &mut PrimitiveKind) -> Option<&mut TypedBuffer> {
    match primitive {
        PrimitiveKind::Lines(l) => Some(&mut l.positions),
        PrimitiveKind::Scatter(s) => Some(&mut s.positions),
        _ => None,
    }
}

/// When `new` gives the id of the points of `old` without the points, move them from `old` into
/// `new`, and return the simplified versions made from them.
fn take_points(new: &mut PrimitiveKind, old: &mut PlotEntry) -> Option<(Option<LineLod>, Option<ScatterLod>)> {
    let new_points = positions_mut(new)?;
    let old_points = positions_mut(&mut old.payload.primitive)?;
    if new_points.id == 0 || new_points.id != old_points.id || !new_points.bytes.is_empty() {
        return None;
    }
    std::mem::swap(new_points, old_points);
    Some((old.line_lod.take(), old.scatter_lod.take()))
}

fn build_lods(primitive: &PrimitiveKind) -> (Option<LineLod>, Option<ScatterLod>) {
    match primitive {
        PrimitiveKind::Lines(lines) if !lines.is_segments => {
            if let Ok(pos) = lines.positions.as_f32() {
                return (Some(LineLod::build(&pos)), None);
            }
            (None, None)
        }
        PrimitiveKind::Scatter(scatter) => {
            if let Ok(pos) = scatter.positions.as_f32() {
                let lod = ScatterLod::build(&pos);
                if !lod.levels.is_empty() {
                    return (None, Some(lod));
                }
            }
            (None, None)
        }
        _ => (None, None),
    }
}

fn apply_buffer_patch(
    primitive: &mut PrimitiveKind,
    field: &str,
    offset_elems: u32,
    total_elems: u32,
    patch: TypedBuffer,
) -> bool {
    let Some(target) = positions_mut(primitive).filter(|_| field == "positions") else {
        return false;
    };
    if target.dtype != patch.dtype {
        return false;
    }
    let elem_bytes = target.dtype.byte_size();
    let total_bytes = (total_elems as usize) * elem_bytes;
    let offset_bytes = (offset_elems as usize) * elem_bytes;
    // A patch that replaces the whole buffer, as each frame of a stream does, is kept as it came.
    if offset_bytes == 0 && patch.bytes.len() == total_bytes {
        target.set_raw_bytes(total_elems, patch.bytes.into_vec());
        return true;
    }
    let mut vec = target.bytes.to_vec();
    if vec.len() != total_bytes {
        vec.resize(total_bytes, 0);
    }
    let end = (offset_bytes + patch.bytes.len()).min(vec.len());
    let copy_len = end.saturating_sub(offset_bytes);
    vec[offset_bytes..offset_bytes + copy_len].copy_from_slice(&patch.bytes[..copy_len]);
    target.set_raw_bytes(total_elems, vec);
    true
}

/// Projection and view matrices for both `space` and `markerspace`.
#[derive(Debug, Clone, Copy)]
pub struct SpaceMatrices {
    pub space_view: Mat4,
    pub space_proj: Mat4,
    pub space_pv: Mat4,
    pub marker_pv: Mat4,
    pub preprojection: Mat4,
}

/// Compute view, projection, projectionview, marker_pv, and preprojection matrices for a plot's `CoordSpace`.
pub fn space_matrices(
    scene: &SceneState,
    space: CoordSpace,
    markerspace: CoordSpace,
    billboard: bool,
) -> SpaceMatrices {
    let (_, _, w, h) = (
        scene.viewport[0],
        scene.viewport[1],
        scene.viewport[2].max(1.0),
        scene.viewport[3].max(1.0),
    );
    let data_view = Mat4::from_cols_array(&scene.camera.view);
    let data_proj = Mat4::from_cols_array(&scene.camera.projection);
    let data_pv = Mat4::from_cols_array(&scene.camera.projectionview);
    let pixel_proj = Mat4::from_cols_array(&crate::camera::makie_ortho(
        0.0, w, 0.0, h, -10_000.0, 10_000.0,
    ));
    let relative_proj = Mat4::from_cols_array(&[
        2.0, 0.0, 0.0, 0.0, 0.0, 2.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, -1.0, -1.0, 0.0, 1.0,
    ]);
    let clip_proj = Mat4::IDENTITY;

    let (view, proj, pv) = match space {
        CoordSpace::Data => (data_view, data_proj, data_pv),
        CoordSpace::Pixel => (Mat4::IDENTITY, pixel_proj, pixel_proj),
        CoordSpace::Relative => (Mat4::IDENTITY, relative_proj, relative_proj),
        CoordSpace::Clip => (Mat4::IDENTITY, clip_proj, clip_proj),
    };
    let (_m_view, m_proj, m_pv) = match markerspace {
        CoordSpace::Data => (data_view, data_proj, data_pv),
        CoordSpace::Pixel => (Mat4::IDENTITY, pixel_proj, pixel_proj),
        CoordSpace::Relative => (Mat4::IDENTITY, relative_proj, relative_proj),
        CoordSpace::Clip => (Mat4::IDENTITY, clip_proj, clip_proj),
    };
    let marker_pv = if billboard && matches!(markerspace, CoordSpace::Data) {
        m_proj
    } else {
        m_pv
    };
    let preprojection = marker_pv.inverse() * pv;
    SpaceMatrices {
        space_view: view,
        space_proj: proj,
        space_pv: pv,
        marker_pv,
        preprojection,
    }
}

/// Compute effective light direction (accounting for `camera_relative` flag).
pub fn effective_light_dir(scene: &SceneState) -> Vec3 {
    let dir = Vec3::from_array(scene.lights.dir_direction);
    let out = if scene.lights.camera_relative {
        let view = Mat4::from_cols_array(&scene.camera.view);
        let inv3 = Mat3::from_mat4(view).inverse();
        inv3 * dir
    } else {
        dir
    };
    out.normalize_or_zero()
}

/// Packed directional and point lights ready for GPU shaders.
#[derive(Debug, Clone, Copy, Default)]
pub struct ResolvedLights {
    pub dir_dirs: [[f32; 4]; 4],
    pub dir_colors: [[f32; 4]; 4],
    pub num_dir: u32,
    pub point_pos: [[f32; 4]; 4],
    pub point_colors: [[f32; 4]; 4],
    pub num_point: u32,
}

/// Resolve up to 4 directional lights and 4 point lights from `SceneState`.
pub fn resolve_scene_lights(scene: &SceneState) -> ResolvedLights {
    let mut out = ResolvedLights::default();
    let view = Mat4::from_cols_array(&scene.camera.view);
    let inv3 = Mat3::from_mat4(view).inverse();

    if scene.lights.dir_lights.is_empty() {
        let d = effective_light_dir(scene);
        out.dir_dirs[0] = [d.x, d.y, d.z, 0.0];
        let c = scene.lights.dir_color;
        out.dir_colors[0] = [c[0], c[1], c[2], 1.0];
        out.num_dir = 1;
    } else {
        for (i, dl) in scene.lights.dir_lights.iter().take(4).enumerate() {
            let raw = Vec3::from_array(dl.direction);
            let dir = if dl.camera_relative { inv3 * raw } else { raw }.normalize_or_zero();
            out.dir_dirs[i] = [dir.x, dir.y, dir.z, 0.0];
            out.dir_colors[i] = [dl.color[0], dl.color[1], dl.color[2], 1.0];
            out.num_dir += 1;
        }
    }

    for (i, pl) in scene.lights.point_lights.iter().take(4).enumerate() {
        out.point_pos[i] = [pl.position[0], pl.position[1], pl.position[2], pl.attenuation[0]];
        out.point_colors[i] = [pl.color[0], pl.color[1], pl.color[2], pl.attenuation[1]];
        out.num_point += 1;
    }

    out
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use wgpu_makie_proto::{AxisScale, CameraState, GlyphMetric, LightState};

    fn hello(title: &str) -> ServerMessage {
        ServerMessage::Hello {
            protocol_version: 1,
            title: title.into(),
            size: [400, 300],
            px_per_unit: 2.0,
        }
    }

    #[test]
    fn hello_starts_a_new_figure_and_keeps_the_glyph_atlas() {
        let mut graph = SceneGraph::default();
        graph.apply(hello("first"));
        graph.apply(ServerMessage::UpsertScene { scene: dummy_scene(7, 1.0) });
        graph.glyph_metrics.insert(
            65,
            GlyphMetric { char_code: 65, uv_rect: [0.0; 4], bearing: [0.0; 2], scale: [1.0; 2], advance: 1.0, outline: Vec::new() },
        );
        graph.atlas_size = [1024, 1024];
        graph.editor_visible = true;
        let revision = graph.revision;

        graph.apply(hello("second"));
        assert!(graph.scenes.is_empty() && graph.scene_order.is_empty());
        assert_eq!(graph.title, "second");
        assert!(graph.glyph_metrics.contains_key(&65));
        assert_eq!(graph.atlas_size, [1024, 1024]);
        assert!(graph.editor_visible);
        assert!(graph.revision > revision);
    }

    pub(crate) fn dummy_scene(id: u64, proj_00: f32) -> SceneState {
        let mut proj = Mat4::IDENTITY.to_cols_array();
        proj[0] = proj_00;
        SceneState {
            id,
            parent: None,
            viewport: [0.0, 0.0, 400.0, 300.0],
            background: [1.0; 4],
            clear: true,
            visible: true,
            z: 0.0,
            scroll: [0.0; 2],
            scroll_area: None,
            camera: CameraState {
                view: Mat4::IDENTITY.to_cols_array(),
                projection: proj,
                projectionview: proj,
                eyeposition: [0.0, 0.0, 1.0],
                resolution: [400.0, 300.0],
                is_3d: false,
                lookat: [0.0; 3],
                upvector: [0.0, 1.0, 0.0],
                fov: 45.0,
                near: -1.0,
                far: 1.0,
            },
            lights: LightState {
                ambient: [0.3; 3],
                dir_color: [0.8; 3],
                dir_direction: [1.0; 3],
                camera_relative: false,
                dir_lights: vec![],
                point_lights: vec![],
            },
        }
    }

    fn dummy_axis(axis_id: u64, scene_id: u64, limits: [f64; 4]) -> AxisMeta {
        AxisMeta {
            axis_id,
            data_scene_id: scene_id,
            block_scene_id: scene_id,
            limits,
            reset_limits: [0.0, 0.0, 10.0, 10.0],
            xscale: AxisScale::Linear,
            yscale: AxisScale::Linear,
            xreversed: false,
            yreversed: false,
            rescaling: Default::default(),
            protrusions: [0.0; 4],
            xaxis_top: false,
            yaxis_right: false,
            linked_x: vec![],
            linked_y: vec![],
            makie_tick_plot_ids: vec![],
            custom_xticks: false,
            custom_yticks: false,
            xlabel: String::new(),
            ylabel: String::new(),
            title: String::new(),
            decorations: Default::default(),
        }
    }

    #[test]
    fn ack_interaction_keeps_a_moved_3d_camera_until_julia_has_seen_it() {
        let mut graph = SceneGraph::default();
        graph.apply(ServerMessage::UpsertScene { scene: dummy_scene(1, 0.2) });

        // The viewer moved the camera at seq 5; Julia has seen up to seq 3.
        graph.acked_interaction_seq = 3;
        graph.local_cam3d_seq.insert(1, 5);
        graph.scenes.get_mut(&1).unwrap().state.camera.eyeposition = [9.0, 9.0, 9.0];

        // An older camera from Julia does not undo the move.
        graph.apply(ServerMessage::UpsertScene { scene: dummy_scene(1, 0.123) });
        assert_eq!(graph.scenes[&1].state.camera.eyeposition, [9.0, 9.0, 9.0]);

        // Once Julia has seen seq 5, its camera applies.
        graph.apply(ServerMessage::AckInteraction { seq: 5 });
        graph.apply(ServerMessage::UpsertScene { scene: dummy_scene(1, 0.123) });
        assert_eq!(graph.scenes[&1].state.camera.eyeposition, [0.0, 0.0, 1.0]);
    }

    #[test]
    fn scene_order_preserves_insertion_order_and_groups() {
        let mut graph = SceneGraph::default();
        let mut root = dummy_scene(100, 0.2);
        root.parent = None;
        let mut ax_block = dummy_scene(50, 0.2);
        ax_block.parent = Some(100);
        let mut ax_data = dummy_scene(200, 0.2);
        ax_data.parent = Some(50);
        // Smaller numeric ID added later must still come after ax_block
        let mut ins_block = dummy_scene(10, 0.2);
        ins_block.parent = Some(100);
        let mut ins_data = dummy_scene(5, 0.2);
        ins_data.parent = Some(10);

        for sc in [root, ax_block, ax_data, ins_block, ins_data] {
            graph.apply(ServerMessage::UpsertScene { scene: sc });
        }
        assert_eq!(graph.scene_order, vec![100, 50, 200, 10, 5]);
        assert_eq!(
            graph.scene_render_groups(),
            vec![vec![100], vec![50, 200], vec![10, 5]]
        );
    }

    // The menu 50 has an open list, 200. The user raised the inset axis 10. The legend 60 holds its
    // entries, 61, a little above itself, so they stay in its group.
    #[test]
    fn a_raised_scene_is_drawn_after_every_block() {
        let mut graph = SceneGraph::default();
        let scene = |id, parent, z| SceneState { parent, z, ..dummy_scene(id, 0.2) };
        for s in [
            scene(100, None, 0.0),
            scene(50, Some(100), 0.0),
            scene(200, Some(50), 200.0),
            scene(201, Some(200), 200.0),
            scene(51, Some(50), 0.0),
            scene(10, Some(100), 150.0),
            scene(11, Some(10), 150.0),
            scene(60, Some(100), 0.0),
            scene(61, Some(60), 10.0),
        ] {
            graph.apply(ServerMessage::UpsertScene { scene: s });
        }
        assert_eq!(
            graph.scene_render_groups(),
            vec![vec![100], vec![50, 51], vec![60, 61], vec![10, 11], vec![200, 201]]
        );
    }

    // The list 50 holds a text field, 51. Scene 60 lies beside the list.
    #[test]
    fn a_scroll_moves_the_scenes_inside() {
        let mut graph = SceneGraph::default();
        let list = SceneState { parent: Some(100), scroll: [0.0, 25.0], ..dummy_scene(50, 0.2) };
        for scene in [
            dummy_scene(100, 0.2),
            SceneState { parent: Some(50), viewport: [10.0, 20.0, 80.0, 30.0], ..dummy_scene(51, 0.2) },
            SceneState { parent: Some(100), ..dummy_scene(60, 0.2) },
            list.clone(),
        ] {
            graph.apply(ServerMessage::UpsertScene { scene });
        }
        let y = |graph: &SceneGraph, id: u64| graph.scenes[&id].state.viewport[1];
        assert_eq!([y(&graph, 50), y(&graph, 51), y(&graph, 60)], [25.0, 45.0, 0.0]);
        // The window, 300 points high, cuts the top of the list.
        assert_eq!(graph.scenes[&50].shown, [0.0, 25.0, 400.0, 275.0]);
        assert_eq!(graph.scenes[&51].shown, [10.0, 45.0, 80.0, 30.0]);
        // The user makes the window higher, so it shows all of the list.
        let window = SceneState { viewport: [0.0, 0.0, 400.0, 400.0], ..dummy_scene(100, 0.2) };
        graph.apply(ServerMessage::UpsertScene { scene: window });
        assert_eq!(graph.scenes[&50].shown, [0.0, 25.0, 400.0, 300.0]);
        graph.apply(ServerMessage::UpsertScene { scene: SceneState { scroll: [0.0; 2], ..list } });
        assert_eq!([y(&graph, 50), y(&graph, 51), y(&graph, 60)], [0.0, 20.0, 0.0]);
    }
}
