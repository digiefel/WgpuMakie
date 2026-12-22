//! Embeddable WgpuMakie viewer host without `winit` ownership, for Tauri and WebAssembly.

use std::io::Cursor;
use wgpu_makie_editor::{
    draw_canvas_overlays, draw_editor_panel, draw_inline_text_editor, draw_inspector_dock,
    draw_toolbar, show_timeline_bar, EditorAction, EditorModel,
};
use wgpu_makie_proto::{
    read_frame, ClientMessage, EditorCommand, LayoutBlockKind, PointerEventKind, ProtoError,
    ServerMessage,
};
use wgpu_makie_render::{RenderPipelines, WgpuRenderer};
#[cfg(not(target_arch = "wasm32"))]
use wgpu_makie_scene::{element_data_pos, format_tooltip, resolve_picked_sample};
use wgpu_makie_scene::{
    point_inside_legend, CameraController, DirectManipController, InteractionUpdate, Scroller, PIXELS_PER_STEP,
    SceneGraph, ToolMode,
};

/// Embeddable plot and editor session that hosts can drive inside any wgpu surface and egui UI.
pub struct EmbeddedViewer {
    pub graph: SceneGraph,
    pub camera: CameraController,
    scroller: Scroller,
    pub manip: DirectManipController,
    pub editor: EditorModel,
    pub renderer: WgpuRenderer,
    pub hover_tooltip: Option<String>,
    pointer_unitless: [f64; 2],
    buttons_mask: u8,
    mods_mask: u8,
    interaction_seq: u64,
    outbound: Vec<ClientMessage>,
}

impl EmbeddedViewer {
    /// Construct a new embedded viewer bound to an existing `wgpu` device and queue.
    pub fn new(
        device: &wgpu::Device,
        queue: &wgpu::Queue,
        color_format: wgpu::TextureFormat,
    ) -> Self {
        Self::with_pipelines(device, queue, RenderPipelines::new(device, color_format))
    }

    /// Construct a new embedded viewer that draws with `pipelines`, made on the same `device`.
    pub fn with_pipelines(
        device: &wgpu::Device,
        queue: &wgpu::Queue,
        pipelines: RenderPipelines,
    ) -> Self {
        Self {
            graph: SceneGraph {
                px_per_unit: 1.0,
                size: [900, 600],
                editor_visible: false,
                ..Default::default()
            },
            camera: CameraController::default(),
            scroller: Scroller::default(),
            manip: DirectManipController::default(),
            editor: EditorModel::new(),
            renderer: WgpuRenderer::with_pipelines(device, queue, pipelines),
            hover_tooltip: None,
            pointer_unitless: [0.0, 0.0],
            buttons_mask: 0,
            mods_mask: 0,
            interaction_seq: 0,
            outbound: Vec::new(),
        }
    }

    /// Apply a decoded [`ServerMessage`] to either the editor model or the retained scene graph.
    pub fn apply_server_message(&mut self, msg: ServerMessage) {
        let editor_off = matches!(&msg, ServerMessage::SetEditorVisible { visible: false });
        if let ServerMessage::LayoutPreview { seq, layouts } = msg {
            self.outbound.extend(self.manip.on_layout_preview(seq, layouts));
        } else if !self.editor.apply_server_message(&msg) {
            self.graph.apply(msg);
        }
        if editor_off {
            self.close_editor_interactions();
        }
    }

    fn close_editor_interactions(&mut self) {
        self.manip.cancel_drag();
        self.editor.inline_edit_mark = None;
        self.editor.annotate_menu_open = false;
        self.editor.pending_edit_newest_text = false;
        if self.editor.tool_mode != ToolMode::Brush {
            self.editor.tool_mode = ToolMode::Navigate;
        }
    }

    /// Apply a single unframed MessagePack [`ServerMessage`] payload (such as a WebSocket message).
    pub fn apply_raw_message_bytes(&mut self, bytes: &[u8]) -> Result<(), ProtoError> {
        let msg: ServerMessage = rmp_serde::from_slice(bytes)?;
        self.apply_server_message(msg);
        Ok(())
    }

    /// Apply one or more length-prefixed MessagePack frames, returning the number decoded.
    pub fn apply_server_frame_bytes(&mut self, bytes: &[u8]) -> Result<usize, ProtoError> {
        let mut cursor = Cursor::new(bytes);
        let mut count = 0usize;
        while let Some(msg) = read_frame::<_, ServerMessage>(&mut cursor)? {
            self.apply_server_message(msg);
            count += 1;
        }
        Ok(count)
    }

    /// Drain queued outbound [`ClientMessage`] values produced by interactions and editor edits.
    pub fn drain_outbound(&mut self) -> Vec<ClientMessage> {
        std::mem::take(&mut self.outbound)
    }

    /// Drain queued outbound messages encoded as unframed MessagePack payloads.
    pub fn drain_outbound_raw(&mut self) -> Result<Vec<Vec<u8>>, ProtoError> {
        let msgs = self.drain_outbound();
        let mut out = Vec::with_capacity(msgs.len());
        for m in msgs {
            out.push(rmp_serde::to_vec_named(&m)?);
        }
        Ok(out)
    }

    /// Prepare GPU resources and encode the plot render pass into `color_view`.
    pub fn prepare_and_encode(
        &mut self,
        device: &wgpu::Device,
        queue: &wgpu::Queue,
        encoder: &mut wgpu::CommandEncoder,
        color_view: &wgpu::TextureView,
        fb_width: u32,
        fb_height: u32,
    ) {
        let w = fb_width.max(1);
        let h = fb_height.max(1);
        self.renderer
            .prepare(device, queue, &mut self.graph, w, h);
        let bg = root_clear_color(&self.graph);
        self.renderer
            .encode_render_pass(encoder, color_view, &self.graph, w, h, bg);
    }

    /// Render the top toolbar UI and queue resulting commands, returning text copied to clipboard.
    pub fn draw_toolbar_ui(&mut self, ui: &mut egui::Ui, fps: f32, frame_ms: f32) -> Option<String> {
        let actions = draw_toolbar(ui, &mut self.editor, &self.graph, fps, frame_ms);
        self.apply_editor_actions(actions)
    }

    /// Render the decoupled plot editor sidebar UI (usable docked or in a separate tiled window).
    pub fn draw_editor_ui(&mut self, ui: &mut egui::Ui) -> Option<String> {
        let actions = draw_editor_panel(ui, &mut self.editor, &mut self.graph);
        self.apply_editor_actions(actions)
    }

    /// Render the standalone click-to-inspect dock UI.
    pub fn draw_inspector_ui(&mut self, ui: &mut egui::Ui) -> Option<String> {
        let actions = draw_inspector_dock(ui, &mut self.editor, &self.graph);
        self.apply_editor_actions(actions)
    }

    /// Render the bottom animation timeline bar when a timeline is attached.
    pub fn draw_timeline_ui(&mut self, ui: &mut egui::Ui) -> Option<String> {
        let actions = show_timeline_bar(ui, &mut self.editor);
        self.apply_editor_actions(actions)
    }

    /// Advance timeline playback by `dt_secs` and queue any resulting `TimelineSeek` command.
    pub fn step_playback(&mut self, dt_secs: f64) {
        if let Some(act) = self.editor.step_playback(dt_secs) {
            let _ = self.apply_editor_actions(vec![act]);
        }
    }

    /// Lay out, with egui, the toolbar at the top, the editor panel at the right when it is open,
    /// the timeline bar of an animation at the bottom, and over the plot the handles of the marks,
    /// the inline text editor and the rectangle of a drag that zooms. Gives the rectangle that is
    /// left for the plot, in points from the top left corner, and the text that the user copied,
    /// such as the code of the plot.
    ///
    /// The host draws the plot in that rectangle: it gives the rectangle in pixels to
    /// `WgpuRenderer::set_plot_offset_px` and `set_plot_clip_rect_px`, and the figure in Julia
    /// gets its size.
    pub fn show_ui(&mut self, ui: &mut egui::Ui) -> (egui::Rect, Option<String>) {
        let mut actions = Vec::new();
        if !self.graph.toolbar_hidden {
            egui::Panel::top("wgpu_makie_top").show(ui, |ui| {
                actions.extend(draw_toolbar(ui, &mut self.editor, &self.graph, 0.0, 0.0));
            });
        }
        if self.graph.editor_visible {
            egui::Panel::right("wgpu_makie_editor")
                .resizable(true)
                .default_size(268.0)
                .min_size(225.0)
                .max_size(420.0)
                .show(ui, |ui| {
                    actions.extend(draw_editor_panel(ui, &mut self.editor, &mut self.graph));
                });
        }
        actions.extend(show_timeline_bar(ui, &mut self.editor));
        let plot = ui.available_rect_before_wrap();
        draw_canvas_overlays(ui.ctx(), &self.graph, &self.manip, &self.editor, plot);
        actions.extend(draw_inline_text_editor(ui.ctx(), &self.graph, &mut self.editor, plot));
        let copied = self.apply_editor_actions(actions);
        (plot, copied)
    }

    /// Render mark handles, layout split dividers, and brush overlays over the canvas.
    pub fn draw_overlays_ui(&self, ctx: &egui::Context, plot_rect_pts: egui::Rect) {
        draw_canvas_overlays(ctx, &self.graph, &self.manip, &self.editor, plot_rect_pts);
    }

    fn apply_editor_actions(&mut self, actions: Vec<EditorAction>) -> Option<String> {
        let mut copied = None;
        for act in actions {
            match act {
                EditorAction::ToggleEditor => {
                    self.graph.editor_visible = !self.graph.editor_visible;
                    if !self.graph.editor_visible {
                        self.close_editor_interactions();
                    }
                    self.outbound.push(ClientMessage::EditorVisibilityChanged {
                        visible: self.graph.editor_visible,
                    });
                }
                EditorAction::CopyToClipboard(text) => {
                    copied = Some(text);
                }
                EditorAction::Send(msg) => {
                    if let ClientMessage::PlotVisibilityChanged { plot_id, visible } = &msg {
                        if let Some(entry) = self.graph.plots.get_mut(plot_id) {
                            entry.payload.visible = *visible;
                        }
                    }
                    self.outbound.push(msg);
                }
            }
        }
        copied
    }

    fn push_interaction_update(&mut self, upd: InteractionUpdate) {
        match upd {
            InteractionUpdate::None => {}
            InteractionUpdate::Camera3D(scene_id, eyeposition, lookat, upvector, fov) => {
                self.interaction_seq += 1;
                let seq = self.interaction_seq;
                self.graph.local_cam3d_seq.insert(scene_id, seq);
                self.outbound.push(ClientMessage::Camera3DChanged {
                    scene_id,
                    eyeposition,
                    lookat,
                    upvector,
                    fov,
                    seq,
                });
            }
        }
    }

    /// Notify logical viewport size and pixel ratio changes.
    pub fn on_resize(&mut self, logical_width: u32, logical_height: u32, px_per_unit: f32) {
        self.graph.px_per_unit = px_per_unit.max(0.5);
        self.graph.size = [logical_width.max(1), logical_height.max(1)];
    }

    /// Handle pointer movement in Makie unitless bottom-left coordinates.
    pub fn on_pointer_move(&mut self, x: f64, y: f64) {
        self.pointer_unitless = [x, y];
        if self.manip.active_drag.is_some() {
            let mo = self
                .manip
                .on_pointer_move(&self.graph, self.editor.doc.as_ref(), self.pointer_unitless);
            if let Some(br) = mo.brush {
                self.editor.brush = Some(br);
            }
            self.outbound.extend(mo.messages);
        } else if self.editor.tool_mode == ToolMode::Navigate {
            let upd = self.camera.on_pointer_move(&mut self.graph, self.pointer_unitless);
            self.push_interaction_update(upd);
            let dragging = self.camera.gesture_3d.is_some();
            if !dragging {
                self.outbound.push(ClientMessage::PointerEvent {
                    x,
                    y,
                    buttons: self.buttons_mask,
                    modifiers: self.mods_mask,
                    kind: PointerEventKind::Move,
                    scroll: [0.0, 0.0],
                });
            }
        }
    }

    /// Handle mouse press (`0 = left, 1 = right, 2 = middle`) in bottom-left coordinates.
    pub fn on_pointer_down(&mut self, button: u8, modifiers: u8) {
        self.mods_mask = modifiers;
        if button < 3 {
            self.buttons_mask |= 1u8 << button;
            let mut handled_by_manip = false;
            if self.editor.tool_mode != ToolMode::Navigate && button == 0 {
                let mo = self.manip.on_pointer_down(
                    &self.graph,
                    self.editor.doc.as_ref(),
                    self.editor.tool_mode,
                    self.pointer_unitless,
                    button,
                );
                if mo.selected_mark.is_some() {
                    self.editor.selected_mark = mo.selected_mark;
                }
                self.outbound.extend(mo.messages);
                handled_by_manip = true;
            } else if self.graph.editor_visible
                && self.editor.tool_mode == ToolMode::Navigate
                && button == 0
                && (modifiers & 0b0010) == 0
            {
                let mo = self.manip.on_pointer_down(
                    &self.graph,
                    self.editor.doc.as_ref(),
                    ToolMode::Navigate,
                    self.pointer_unitless,
                    0,
                );
                if self.manip.active_drag.is_some() {
                    if mo.selected_mark.is_some() {
                        self.editor.selected_mark = mo.selected_mark;
                    }
                    self.outbound.extend(mo.messages);
                    handled_by_manip = true;
                }
            }
            if !handled_by_manip {
                let on_legend = self.editor.tool_mode == ToolMode::Navigate
                    && point_inside_legend(&self.graph, self.pointer_unitless);
                if on_legend {
                    self.outbound.push(ClientMessage::PointerEvent {
                        x: self.pointer_unitless[0],
                        y: self.pointer_unitless[1],
                        buttons: self.buttons_mask,
                        modifiers,
                        kind: PointerEventKind::Down,
                        scroll: [0.0, 0.0],
                    });
                } else {
                    let upd = self.camera.on_pointer_down(
                        &mut self.graph,
                        self.pointer_unitless,
                        button,
                        modifiers,
                    );
                    let cam_consumed = self.camera.gesture_3d.is_some()
                        || !matches!(upd, InteractionUpdate::None);
                    self.push_interaction_update(upd);
                    if !cam_consumed {
                        self.outbound.push(ClientMessage::PointerEvent {
                            x: self.pointer_unitless[0],
                            y: self.pointer_unitless[1],
                            buttons: self.buttons_mask,
                            modifiers,
                            kind: PointerEventKind::Down,
                            scroll: [0.0, 0.0],
                        });
                    }
                }
            }
        }
    }

    /// Handle mouse release.
    pub fn on_pointer_up(&mut self, button: u8) {
        if button < 3 {
            let bit = 1u8 << button;
            self.buttons_mask &= !bit;
            if button == 0 && self.manip.active_drag.is_some() {
                if self.manip.clicked_block(self.pointer_unitless) == Some(LayoutBlockKind::Legend) {
                    self.manip.cancel_drag();
                    self.outbound.push(ClientMessage::PointerEvent {
                        x: self.pointer_unitless[0],
                        y: self.pointer_unitless[1],
                        buttons: self.buttons_mask | bit,
                        modifiers: self.mods_mask,
                        kind: PointerEventKind::Down,
                        scroll: [0.0, 0.0],
                    });
                    self.outbound.push(ClientMessage::PointerEvent {
                        x: self.pointer_unitless[0],
                        y: self.pointer_unitless[1],
                        buttons: self.buttons_mask,
                        modifiers: self.mods_mask,
                        kind: PointerEventKind::Up,
                        scroll: [0.0, 0.0],
                    });
                } else {
                    let mo = self
                        .manip
                        .on_pointer_up(&self.graph, self.editor.doc.as_ref(), self.pointer_unitless);
                    if mo.clear_brush {
                        self.editor.brush = None;
                    } else if let Some(br) = mo.brush {
                        self.editor.brush = Some(br);
                    }
                    if let Some((fwd, inv)) = mo.undo_pair {
                        self.editor.push_undo_pair(
                            ClientMessage::EditorCommand { command: fwd },
                            ClientMessage::EditorCommand { command: inv },
                        );
                    }
                    let created = !mo.messages.is_empty();
                    for msg in mo.messages {
                        match &msg {
                            ClientMessage::EditorCommand {
                                command: cmd @ EditorCommand::AddMark { .. },
                            } => self.editor.record_pending_add_mark(cmd.clone()),
                            ClientMessage::EditorCommand {
                                command: cmd @ EditorCommand::AddInset { .. },
                            } => self.editor.record_pending_add_inset(cmd.clone()),
                            _ => {}
                        }
                        self.outbound.push(msg);
                    }
                    if created && !matches!(self.editor.tool_mode, ToolMode::Brush | ToolMode::Edit) {
                        self.editor.tool_mode = ToolMode::Navigate;
                    }
                }
            } else {
                // Makie gets every release that the 3D camera does not take, so that a zoom or a
                // pan that it started in Julia ends.
                let had_gesture = self.camera.gesture_3d.is_some();
                let upd = self.camera.on_pointer_up(&mut self.graph, self.pointer_unitless);
                self.push_interaction_update(upd);
                if !had_gesture {
                    self.outbound.push(ClientMessage::PointerEvent {
                        x: self.pointer_unitless[0],
                        y: self.pointer_unitless[1],
                        buttons: self.buttons_mask,
                        modifiers: self.mods_mask,
                        kind: PointerEventKind::Up,
                        scroll: [0.0, 0.0],
                    });
                }
            }
        }
    }

    /// A scroll of `dx` and `dy` steps. Positive steps move the content right and down, as GLFW
    /// gives them to GLMakie: `dy > 0` is a turn of a mouse wheel away from the user. A step is
    /// one notch of a mouse wheel. The viewer zooms a 3D scene; Makie zooms or pans an axis.
    pub fn on_scroll(&mut self, dx: f64, dy: f64, modifiers: u8) {
        self.mods_mask = modifiers;
        if self.scroller.on_points(&mut self.graph, self.pointer_unitless, dy * PIXELS_PER_STEP) {
            if let Some((scene_id, scrolled, version)) = self.scroller.take_moved(&self.graph) {
                self.outbound.push(ClientMessage::SceneScrolled { scene_id, scrolled, version });
            }
            return;
        }
        let clamped_dy = dy.clamp(-5.0, 5.0);
        let upd = self.camera.on_scroll(&mut self.graph, self.pointer_unitless, [0.0, clamped_dy]);
        let cam_consumed = !matches!(upd, InteractionUpdate::None);
        self.push_interaction_update(upd);
        if !cam_consumed && self.editor.tool_mode == ToolMode::Navigate {
            self.outbound.push(ClientMessage::PointerEvent {
                x: self.pointer_unitless[0],
                y: self.pointer_unitless[1],
                buttons: self.buttons_mask,
                modifiers,
                kind: PointerEventKind::Scroll,
                scroll: [dx, clamped_dy],
            });
        }
    }

    /// Give Makie a key that went down or up while the plot has the keyboard, so that holding x
    /// limits a zoom to x, for example. `name` is the name that the browser gives the key, such as
    /// `x`, ` ` or `ArrowLeft`; Julia reads the names of winit, which the native viewer sends.
    pub fn on_key(&mut self, name: &str, pressed: bool, modifiers: u8) {
        self.mods_mask = modifiers;
        let key = match name {
            " " => "Space".to_string(),
            "Enter" | "Escape" => name.to_string(),
            _ if name.chars().count() == 1 => name.to_string(),
            _ => format!("Named({name})"),
        };
        let types_text = name.chars().count() == 1 && modifiers & 0b0110 == 0;
        self.outbound.push(ClientMessage::KeyEvent {
            key,
            pressed,
            modifiers,
            text: (pressed && types_text).then(|| name.to_string()),
        });
    }

    /// Update the hover tooltip using GPU picking on native targets (noop on WASM where sync readback is skipped).
    pub fn update_hover_pick(
        &mut self,
        #[allow(unused)] device: &wgpu::Device,
        #[allow(unused)] queue: &wgpu::Queue,
        #[allow(unused)] fb_width: u32,
        #[allow(unused)] fb_height: u32,
    ) {
        if !self.editor.show_inspector_dock {
            self.hover_tooltip = None;
            self.editor.hovered_sample = None;
            return;
        }
        #[cfg(not(target_arch = "wasm32"))]
        {
            let x = self.pointer_unitless[0].round() as i32;
            let y = self.pointer_unitless[1].round() as i32;
            let Ok(hits) = self.renderer.pick_region(
                device,
                queue,
                &mut self.graph,
                fb_width,
                fb_height,
                x,
                y,
                5,
            ) else {
                self.hover_tooltip = None;
                self.editor.hovered_sample = None;
                return;
            };
            let Some(&(plot_id, raw_elem_idx)) = hits.first() else {
                self.hover_tooltip = None;
                self.editor.hovered_sample = None;
                return;
            };
            let resolved =
                resolve_picked_sample(&self.graph, plot_id, raw_elem_idx, self.pointer_unitless);
            let Some(entry) = self.graph.plots.get(&plot_id) else {
                self.hover_tooltip = None;
                self.editor.hovered_sample = None;
                return;
            };
            let is_3d = self.graph.is_3d_scene(entry.payload.scene_id);
            let (elem_idx, pos) = if let Some((idx, dpos, _)) = resolved {
                self.editor.hovered_sample = Some((plot_id, idx, dpos));
                (idx, dpos)
            } else {
                self.editor.hovered_sample = None;
                (
                    raw_elem_idx,
                    [self.pointer_unitless[0], self.pointer_unitless[1], 0.0],
                )
            };
            if let Some(custom) = self.editor.custom_tooltips.get(&(plot_id, elem_idx)) {
                self.hover_tooltip = Some(custom.clone());
            } else {
                self.hover_tooltip = Some(format_tooltip(
                    entry.payload.inspector.as_ref(),
                    pos,
                    elem_idx,
                    is_3d,
                ));
                if self.editor.has_custom_inspector_callback() {
                    self.outbound.push(ClientMessage::EditorCommand {
                        command: EditorCommand::RequestCustomTooltip {
                            plot_id,
                            element_index: elem_idx,
                            pos,
                        },
                    });
                }
            }
        }
    }

    /// Execute click picking and record selection in `EditorModel` and outbound queue.
    pub fn pick_and_select(
        &mut self,
        #[allow(unused)] device: &wgpu::Device,
        #[allow(unused)] queue: &wgpu::Queue,
        #[allow(unused)] fb_width: u32,
        #[allow(unused)] fb_height: u32,
    ) {
        #[cfg(not(target_arch = "wasm32"))]
        {
            let x = self.pointer_unitless[0].round() as i32;
            let y = self.pointer_unitless[1].round() as i32;
            if let Ok(hits) = self.renderer.pick_region(
                device,
                queue,
                &mut self.graph,
                fb_width,
                fb_height,
                x,
                y,
                5,
            ) {
                let (sel, pos) = match hits.first().copied() {
                    Some((p, raw_i)) => {
                        if let Some((ri, rpos, _)) =
                            resolve_picked_sample(&self.graph, p, raw_i, self.pointer_unitless)
                        {
                            (Some((p, ri)), Some(rpos))
                        } else {
                            let fallback_pos = element_data_pos(&self.graph, p, raw_i);
                            (Some((p, raw_i)), fallback_pos)
                        }
                    }
                    None => (None, None),
                };
                self.editor.set_selection(sel, pos);
                let (pid, idx) = match sel {
                    Some((p, i)) => (Some(p), Some(i)),
                    None => (None, None),
                };
                self.outbound.push(ClientMessage::SelectionChanged {
                    plot_id: pid,
                    element_index: idx,
                });
                if let (Some((p, i)), Some(ppos)) =
                    (self.editor.selected_elem, self.editor.selected_pos)
                {
                    if self.editor.has_custom_inspector_callback() {
                        self.outbound.push(ClientMessage::EditorCommand {
                            command: EditorCommand::RequestCustomTooltip {
                                plot_id: p,
                                element_index: i,
                                pos: ppos,
                            },
                        });
                    }
                }
            }
        }
    }
}

fn root_clear_color(graph: &SceneGraph) -> [f32; 4] {
    for &sid in &graph.scene_order {
        if let Some(s) = graph.scenes.get(&sid) {
            if s.state.parent.is_none() && s.state.clear {
                return s.state.background;
            }
        }
    }
    [1.0, 1.0, 1.0, 1.0]
}

#[cfg(test)]
mod tests {
    use super::*;
    use wgpu_makie_proto::{
        write_frame, AxisMeta, AxisScale, CameraState, ColorSource, CoordSpace,
        EditorDocumentSnapshot, EditorLayerSpec, InspectorMeta, LightState, LinesData, PlotPayload,
        PrimitiveKind, ScalarOrBuffer, SceneState, TypedBuffer,
    };
    use wgpu_makie_render::HeadlessRenderer;

    #[test]
    fn embedded_viewer_renders_picks_and_drives_editor_ui() {
        let hr = HeadlessRenderer::new().expect("headless wgpu device");
        let mut ev = EmbeddedViewer::new(&hr.device, &hr.queue, hr.renderer.color_format());

        let proj = glam::Mat4::orthographic_rh_gl(0.0, 10.0, 0.0, 10.0, -10.0, 10.0);
        let msgs = vec![
            ServerMessage::UpsertScene {
                scene: SceneState {
                    id: 1,
                    parent: None,
                    viewport: [0.0, 0.0, 200.0, 200.0],
                    background: [1.0, 1.0, 1.0, 1.0],
                    clear: true,
                    visible: true,
                    z: 0.0,
                    scroll: [0.0; 2],
                    scroll_area: None,
                    camera: CameraState {
                        view: glam::Mat4::IDENTITY.to_cols_array(),
                        projection: proj.to_cols_array(),
                        projectionview: proj.to_cols_array(),
                        eyeposition: [0.0, 0.0, 5.0],
                        resolution: [200.0, 200.0],
                        is_3d: false,
                        lookat: [0.0, 0.0, 0.0],
                        upvector: [0.0, 1.0, 0.0],
                        fov: 45.0,
                        near: -10.0,
                        far: 10.0,
                    },
                    lights: LightState {
                        ambient: [0.3, 0.3, 0.3],
                        dir_color: [0.8, 0.8, 0.8],
                        dir_direction: [1.0, 1.0, 1.0],
                        camera_relative: false,
                        dir_lights: vec![],
                        point_lights: vec![],
                    },
                },
            },
            ServerMessage::UpsertAxisMeta {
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
                    protrusions: [0.0; 4],
                    xaxis_top: false,
                    yaxis_right: false,
                    linked_x: vec![],
                    linked_y: vec![],
                    makie_tick_plot_ids: vec![],
                    custom_xticks: false,
                    custom_yticks: false,
                    xlabel: "x".into(),
                    ylabel: "y".into(),
                    title: "Embed".into(),
                    decorations: Default::default(),
                },
            },
            ServerMessage::UpsertPlot {
                plot: PlotPayload {
                    id: 77,
                    scene_id: 1,
                    z_order: 1,
                    visible: true,
                    inspectable: true,
                    overdraw: false,
                    transparency: false,
                    depth_shift: 0.0,
                    space: CoordSpace::Data,
                    markerspace: CoordSpace::Pixel,
                    model: glam::Mat4::IDENTITY.to_cols_array(),
                    world_normal_matrix: [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
                    clip_planes: vec![],
                    primitive: PrimitiveKind::Lines(LinesData {
                        is_segments: false,
                        positions: TypedBuffer::from_f32(&[0.0, 5.0, 0.0, 10.0, 5.0, 0.0]),
                        colors: ColorSource::Uniform {
                            rgba: [0.1, 0.2, 0.9, 1.0],
                        },
                        linewidth: ScalarOrBuffer::Scalar1(8.0),
                        linecap: 0,
                        joinstyle: 0,
                        miter_limit: 4.0,
                        pattern: None,
                        pattern_length: 1.0,
                        colormap: None,
                    }),
                    inspector: Some(InspectorMeta {
                        label: "Trace".into(),
                        xlabel: "x".into(),
                        ylabel: "y".into(),
                        zlabel: "z".into(),
                        fields: vec![],
                    }),
                },
            },
            ServerMessage::SyncEditorState {
                state: EditorDocumentSnapshot {
                    revision: 0,
                    has_grafico: true,
                    available_columns: vec!["x".into(), "y".into()],
                    columns: Vec::new(),
                    header_data_expr: Some("rows".into()),
                    header_mapping: vec![],
                    layers: vec![EditorLayerSpec {
                        id: 1,
                        name: None,
                        visible: true,
                        data_expr: None,
                        mapping: vec![],
                        analysis_expr: None,
                        plottype_expr: "Lines".into(),
                        visual_kwargs: vec![],
                        is_statement_only: false,
                    }],
                    scales: vec![],
                    coords: vec![],
                    legend: vec![],
                    theme: None,
                    inspector: None,
                    marks: vec![],
                    insets: vec![],
                    layout_settings: vec![],
                    colorbar: vec![],
                    code: "@plot data(rows)".into(),
                    error: None,
                },
            },
        ];

        let mut framed = Vec::new();
        for m in &msgs {
            write_frame(&mut framed, m).unwrap();
        }
        assert_eq!(ev.apply_server_frame_bytes(&framed).unwrap(), 4);
        assert!(ev.editor.has_grafico());

        // Render offscreen and pick line center (100, 100)
        let tex = hr.device.create_texture(&wgpu::TextureDescriptor {
            label: Some("embed_color"),
            size: wgpu::Extent3d {
                width: 200,
                height: 200,
                depth_or_array_layers: 1,
            },
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: hr.renderer.color_format(),
            usage: wgpu::TextureUsages::RENDER_ATTACHMENT,
            view_formats: &[],
        });
        let view = tex.create_view(&Default::default());
        let mut encoder = hr.device.create_command_encoder(&Default::default());
        ev.prepare_and_encode(&hr.device, &hr.queue, &mut encoder, &view, 200, 200);
        hr.queue.submit(Some(encoder.finish()));

        ev.editor.show_inspector_dock = true;
        ev.on_pointer_move(100.0, 100.0);
        ev.pick_and_select(&hr.device, &hr.queue, 200, 200);
        assert_eq!(ev.editor.selected_elem.map(|(p, _)| p), Some(77));
        let out_raw = ev.drain_outbound_raw().unwrap();
        assert!(!out_raw.is_empty());

        let ctx = egui::Context::default();
        let mut ui_out = ctx.run_ui(egui::RawInput::default(), |ui| {
            egui::Panel::top("tb").show(ui, |ui| {
                let _ = ev.draw_toolbar_ui(ui, 120.0, 8.3);
            });
            egui::Panel::right("ed").show(ui, |ui| {
                let _ = ev.draw_editor_ui(ui);
            });
        });
        ui_out.textures_delta.clear();
    }
}
