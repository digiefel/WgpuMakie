//! Reactive editor state model shared between native and embedded WgpuMakie panels.

use std::collections::{HashMap, HashSet};
use wgpu_makie_proto::{
    ClientMessage, EditorCommand, EditorDocumentSnapshot, EditorEntryValue, EditorInspectorSpec,
    EditorLayerSpec, EditorMappingEntry, EditorThemeSpec, ServerMessage, TimelineState,
};
use wgpu_makie_scene::{resolve_picked_sample, BrushSummary, SceneGraph, ToolMode};

/// Active tab inside the right-hand plot editor sidebar.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum EditorTab {
    Layers,
    AxesScales,
    Annotations,
    Style,
    Timeline,
    Inspector,
    Code,
}

impl Default for EditorTab {
    fn default() -> Self {
        Self::Layers
    }
}

/// UI actions emitted by editor panels for the host window or embedder to execute.
#[derive(Debug, Clone, PartialEq)]
pub enum EditorAction {
    Send(ClientMessage),
    ToggleEditor,
    CopyToClipboard(String),
}

/// Pending inline canvas edit of the text of a label.
#[derive(Debug, Clone, PartialEq)]
pub struct InlineTextEdit {
    pub mark_id: u32,
    pub draft: String,
    pub orig_text: String,
    pub anchor_px: [f32; 2],
    pub needs_focus: bool,
}

/// Deferred undo binding for commands whose server-assigned ID arrives on the next snapshot.
#[derive(Debug, Clone)]
pub enum PendingUndoBind {
    AddMark {
        fwd: EditorCommand,
        clear_redo: bool,
    },
    AddInset {
        fwd: EditorCommand,
        clear_redo: bool,
    },
    RestoreMark {
        inv_add: EditorCommand,
    },
    RestoreInset {
        inv_add: EditorCommand,
    },
}

const MAX_UNDO_HISTORY: usize = 256;

/// State model for the modular WgpuMakie plot and layout editor.
#[derive(Debug, Default)]
pub struct EditorModel {
    pub doc: Option<EditorDocumentSnapshot>,
    pub active_tab: EditorTab,
    pub selected_layer: Option<u32>,
    pub selected_elem: Option<(u64, u32)>,
    pub selected_pos: Option<[f64; 3]>,
    /// The layer of the Grafico plot that drew `selected_elem`.
    pub clicked_layer: Option<u32>,
    /// The plot element under the mouse while the inspector is on: its plot, its index and its
    /// values. [`draw_canvas_overlays`](crate::draw_canvas_overlays) marks it and shows its tooltip.
    pub hovered_sample: Option<(u64, u32, [f64; 3])>,
    pub custom_tooltips: HashMap<(u64, u32), String>,
    pub expr_mode: HashSet<String>,
    pub drafts: HashMap<String, String>,
    pub include_imports: bool,
    pub include_figure: bool,
    pub exported_code: String,
    pub copy_notice_frames: u32,
    pub show_inspector_dock: bool,
    pub show_fps: bool,
    pub annotate_menu_open: bool,
    pub expanded_plots: HashSet<u64>,
    pub inline_edit_mark: Option<InlineTextEdit>,
    pub pending_edit_newest_text: bool,
    pub add_attr_key: String,
    pub add_attr_expr: String,
    /// The role that the user just added to the mapping of the header (`None`) or of a layer, and that
    /// has no column yet.
    pub new_mapping: Option<(Option<u32>, String)>,
    pub add_scale_role: String,
    pub add_scale_key: String,
    pub add_scale_expr: String,
    pub add_inspector_field: String,
    pub inspector_title_draft: String,
    pub tool_mode: ToolMode,
    pub selected_mark: Option<u32>,
    pub selected_inset: Option<u32>,
    pub brush: Option<BrushSummary>,
    pub timeline: Option<TimelineState>,
    pub playback_accum_secs: f64,
    pub undo_stack: Vec<(ClientMessage, ClientMessage)>,
    pub redo_stack: Vec<(ClientMessage, ClientMessage)>,
    pub pending_undo_bind: Option<PendingUndoBind>,
    pub dismissed_error: Option<String>,
}

impl EditorModel {
    /// Create a new editor model with inspector dock disabled by default.
    pub fn new() -> Self {
        Self {
            show_inspector_dock: false,
            add_attr_key: String::new(),
            add_attr_expr: String::new(),
            add_scale_role: "color".into(),
            add_scale_key: "colormap".into(),
            add_scale_expr: ":viridis".into(),
            ..Default::default()
        }
    }

    /// The editor of the next figure in the same window, such as a new plot. The choices of the
    /// user stay: the open tab, the docks and the options of the code. What belongs to the figure
    /// goes: its plots, the selection, the history of undo and redo, the edits in progress, and the
    /// rows that add a mapping, an attribute or a scale, whose columns and roles were those of the
    /// figure before.
    pub fn for_next_figure(&self) -> Self {
        Self {
            active_tab: self.active_tab,
            include_imports: self.include_imports,
            include_figure: self.include_figure,
            show_inspector_dock: self.show_inspector_dock,
            show_fps: self.show_fps,
            ..Self::new()
        }
    }

    /// Apply an incoming server message if it targets editor, code export, or custom tooltip state.
    pub fn apply_server_message(&mut self, msg: &ServerMessage) -> bool {
        match msg {
            ServerMessage::SetFpsVisible { visible } => {
                self.show_fps = *visible;
                true
            }
            ServerMessage::SyncEditorState { state } => {
                self.exported_code = state.code.clone();
                if let Some(insp) = &state.inspector {
                    self.inspector_title_draft = insp.title.clone().unwrap_or_default();
                }
                // `selected_layer` is the unfolded layer row. The first snapshot unfolds the first
                // layer, a new layer unfolds when it appears, and a removed layer folds.
                let drawn = |l: &&wgpu_makie_proto::EditorLayerSpec| !l.is_statement_only;
                let added = self.doc.as_ref().and_then(|prev| {
                    state
                        .layers
                        .iter()
                        .filter(drawn)
                        .find(|l| !prev.layers.iter().any(|p| p.id == l.id))
                        .map(|l| l.id)
                });
                if self.doc.is_none() {
                    self.selected_layer = state
                        .layers
                        .iter()
                        .find(drawn)
                        .map(|l| l.id)
                        .or_else(|| if state.has_grafico { Some(0) } else { None });
                } else if added.is_some() {
                    self.selected_layer = added;
                } else if !state.layers.iter().filter(drawn).any(|l| Some(l.id) == self.selected_layer) {
                    self.selected_layer = None;
                }
                // Drop drafts for properties whose server values settled so fresh snapshots display cleanly.
                self.drafts.clear();
                self.dismissed_error = None;
                self.resolve_pending_undo_bind(state);
                self.doc = Some(state.clone());
                true
            }
            ServerMessage::LayerClicked { layer_id } => {
                let listed = self.doc.as_ref().is_some_and(|d| d.layers.iter().any(|l| l.id == *layer_id));
                if self.selected_elem.is_some() && listed {
                    self.clicked_layer = Some(*layer_id);
                    self.selected_layer = Some(*layer_id);
                }
                true
            }
            ServerMessage::CodeExportReply {
                code,
                include_imports,
                include_figure,
            } => {
                self.exported_code = code.clone();
                self.include_imports = *include_imports;
                self.include_figure = *include_figure;
                true
            }
            ServerMessage::InspectorTooltipReply {
                plot_id,
                element_index,
                text,
            } => {
                self.custom_tooltips
                    .insert((*plot_id, *element_index), text.clone());
                true
            }
            ServerMessage::SyncTimelineState { timeline } => {
                self.timeline = Some(timeline.clone());
                true
            }
            ServerMessage::RemovePlot { id } => {
                if self.selected_elem.is_some_and(|(pid, _)| pid == *id) {
                    self.selected_elem = None;
                    self.selected_pos = None;
                }
                if self.hovered_sample.is_some_and(|(pid, _, _)| pid == *id) {
                    self.hovered_sample = None;
                }
                self.expanded_plots.remove(id);
                false
            }
            ServerMessage::Batch { messages } => {
                for m in messages {
                    let _ = self.apply_server_message(m);
                }
                false
            }
            _ => false,
        }
    }

    /// Return `true` when an active timeline is currently playing.
    pub fn is_timeline_playing(&self) -> bool {
        self.timeline
            .as_ref()
            .is_some_and(|t| t.has_timeline && t.playing && t.duration > 0.0)
    }

    /// Advance local timeline playback by `dt_secs`, emitting a seek action at up to 60 Hz.
    pub fn step_playback(&mut self, dt_secs: f64) -> Option<EditorAction> {
        let tl = self.timeline.as_mut()?;
        if !tl.has_timeline || !tl.playing || tl.duration <= 0.0 || dt_secs <= 0.0 {
            return None;
        }
        let speed = tl.speed.max(0.05) as f64;
        let next = tl.current_time + dt_secs * speed;
        if next >= tl.duration {
            if tl.looping {
                tl.current_time = next % tl.duration;
            } else {
                tl.current_time = tl.duration;
                tl.playing = false;
            }
        } else {
            tl.current_time = next;
        }
        self.playback_accum_secs += dt_secs;
        if !tl.playing || self.playback_accum_secs >= 1.0 / 60.0 {
            self.playback_accum_secs = 0.0;
            return Some(EditorAction::Send(ClientMessage::EditorCommand {
                command: EditorCommand::TimelineSeek {
                    time: tl.current_time,
                },
            }));
        }
        None
    }

    /// While the inspector is on, mark the plot element that the user clicked, and open its plot in
    /// the layers of a figure without a Grafico plot. Julia tells which layer of a Grafico plot drew it.
    pub fn set_selection(&mut self, sel: Option<(u64, u32)>, pos: Option<[f64; 3]>) {
        if !self.show_inspector_dock {
            return;
        }
        self.selected_elem = sel;
        self.selected_pos = pos;
        self.clicked_layer = None;
        if let Some((plot_id, _)) = sel {
            self.expanded_plots = HashSet::from([plot_id]);
        }
    }

    /// Show the tooltip of the plot element `hit` that the renderer found at `pointer_px`, or none.
    /// Gives the request for its text, if a Julia function writes the tooltips.
    pub fn hover(
        &mut self,
        graph: &SceneGraph,
        hit: Option<(u64, u32)>,
        pointer_px: [f64; 2],
    ) -> Option<ClientMessage> {
        let before = self.hovered_sample.take();
        let (plot_id, raw_idx) = hit?;
        let (idx, pos, _) = resolve_picked_sample(graph, plot_id, raw_idx, pointer_px)?;
        self.hovered_sample = Some((plot_id, idx, pos));
        if self.hovered_sample == before || self.custom_tooltips.contains_key(&(plot_id, idx)) {
            return None;
        }
        self.request_custom_tooltip(plot_id, idx, pos)
    }

    /// Select the plot element `hit` that the renderer found where the user clicked, at `pointer_px`,
    /// or none. Gives the messages that tell Julia.
    pub fn click(
        &mut self,
        graph: &SceneGraph,
        hit: Option<(u64, u32)>,
        pointer_px: [f64; 2],
    ) -> Vec<ClientMessage> {
        let sample = hit.and_then(|(plot_id, idx)| resolve_picked_sample(graph, plot_id, idx, pointer_px));
        let hit = hit.map(|(plot_id, raw_idx)| (plot_id, sample.map_or(raw_idx, |(idx, _, _)| idx)));
        self.set_selection(hit, sample.map(|(_, pos, _)| pos));
        let mut messages = vec![ClientMessage::SelectionChanged {
            plot_id: hit.map(|(plot_id, _)| plot_id),
            element_index: hit.map(|(_, idx)| idx),
        }];
        if let (Some((plot_id, idx)), Some(pos)) = (self.selected_elem, self.selected_pos) {
            messages.extend(self.request_custom_tooltip(plot_id, idx, pos));
        }
        messages
    }

    fn request_custom_tooltip(&self, plot_id: u64, element_index: u32, pos: [f64; 3]) -> Option<ClientMessage> {
        self.has_custom_inspector_callback().then_some(ClientMessage::EditorCommand {
            command: EditorCommand::RequestCustomTooltip { plot_id, element_index, pos },
        })
    }

    /// Return `true` when the active Grafico inspector uses a custom Julia callback function.
    pub fn has_custom_inspector_callback(&self) -> bool {
        self.doc
            .as_ref()
            .and_then(|d| d.inspector.as_ref())
            .is_some_and(|i| i.has_callback)
    }

    /// Return `true` if a Grafico editable document is attached.
    pub fn has_grafico(&self) -> bool {
        self.doc.as_ref().is_some_and(|d| d.has_grafico)
    }

    /// Return the currently selected layer snapshot when editing a Grafico block plot.
    pub fn active_layer(&self) -> Option<&EditorLayerSpec> {
        let doc = self.doc.as_ref()?;
        let target = self.selected_layer?;
        doc.layers.iter().find(|l| l.id == target)
    }

    /// Emit an editor command, optionally pushing a matching `(forward, inverse)` pair onto undo history.
    fn resolve_pending_undo_bind(&mut self, state: &EditorDocumentSnapshot) {
        let Some(bind) = self.pending_undo_bind.take() else {
            return;
        };
        match bind {
            PendingUndoBind::AddMark { fwd, clear_redo } => {
                if let Some(new_id) = state.marks.iter().map(|m| m.id).max() {
                    let inv = EditorCommand::RemoveLayer { layer_id: new_id };
                    self.undo_stack.push((
                        ClientMessage::EditorCommand { command: fwd },
                        ClientMessage::EditorCommand { command: inv },
                    ));
                    if self.undo_stack.len() > MAX_UNDO_HISTORY {
                        self.undo_stack.remove(0);
                    }
                    if clear_redo {
                        self.redo_stack.clear();
                    }
                }
            }
            PendingUndoBind::AddInset { fwd, clear_redo } => {
                if let Some(new_id) = state.insets.iter().map(|i| i.id).max() {
                    let inv = EditorCommand::RemoveInset { id: new_id };
                    self.undo_stack.push((
                        ClientMessage::EditorCommand { command: fwd },
                        ClientMessage::EditorCommand { command: inv },
                    ));
                    if self.undo_stack.len() > MAX_UNDO_HISTORY {
                        self.undo_stack.remove(0);
                    }
                    if clear_redo {
                        self.redo_stack.clear();
                    }
                }
            }
            PendingUndoBind::RestoreMark { inv_add } => {
                if let Some(new_id) = state.marks.iter().map(|m| m.id).max() {
                    let fwd_rm = EditorCommand::RemoveLayer { layer_id: new_id };
                    self.redo_stack.push((
                        ClientMessage::EditorCommand { command: fwd_rm },
                        ClientMessage::EditorCommand { command: inv_add },
                    ));
                }
            }
            PendingUndoBind::RestoreInset { inv_add } => {
                if let Some(new_id) = state.insets.iter().map(|i| i.id).max() {
                    let fwd_rm = EditorCommand::RemoveInset { id: new_id };
                    self.redo_stack.push((
                        ClientMessage::EditorCommand { command: fwd_rm },
                        ClientMessage::EditorCommand { command: inv_add },
                    ));
                }
            }
        }
    }

    /// Push a ready `(forward, inverse)` client message pair directly onto the undo stack.
    pub fn push_undo_pair(&mut self, forward: ClientMessage, inverse: ClientMessage) {
        if let Some(key) = undo_coalesce_key(&forward) {
            if let Some((prev_fwd, _)) = self.undo_stack.last_mut() {
                if undo_coalesce_key(prev_fwd).as_ref() == Some(&key) {
                    *prev_fwd = forward;
                    self.redo_stack.clear();
                    return;
                }
            }
        }
        self.undo_stack.push((forward, inverse));
        if self.undo_stack.len() > MAX_UNDO_HISTORY {
            self.undo_stack.remove(0);
        }
        self.redo_stack.clear();
    }

    /// Record a deferred undo inverse for an `AddMark` command already queued for sending.
    pub fn record_pending_add_mark(&mut self, fwd: EditorCommand) {
        self.pending_undo_bind = Some(PendingUndoBind::AddMark {
            fwd,
            clear_redo: true,
        });
    }

    /// Record a deferred undo inverse for an `AddInset` command already queued for sending.
    pub fn record_pending_add_inset(&mut self, fwd: EditorCommand) {
        self.pending_undo_bind = Some(PendingUndoBind::AddInset {
            fwd,
            clear_redo: true,
        });
    }

    /// Emit any [`ClientMessage`], optionally recording an undo inverse.
    pub fn push_message(
        &mut self,
        actions: &mut Vec<EditorAction>,
        forward: ClientMessage,
        inverse: Option<ClientMessage>,
    ) {
        if let Some(inv) = inverse {
            self.push_undo_pair(forward.clone(), inv);
        }
        self.send(actions, forward);
    }

    /// Send a message to Julia, and show its edit in the panel at once.
    fn send(&mut self, actions: &mut Vec<EditorAction>, message: ClientMessage) {
        if let (Some(doc), ClientMessage::EditorCommand { command }) = (&mut self.doc, &message) {
            show_edit(doc, command);
        }
        actions.push(EditorAction::Send(message));
    }

    /// Emit an editor command, optionally pushing a matching `(forward, inverse)` pair onto undo history.
    pub fn push_command(
        &mut self,
        actions: &mut Vec<EditorAction>,
        forward: EditorCommand,
        inverse: Option<EditorCommand>,
    ) {
        self.push_message(
            actions,
            ClientMessage::EditorCommand { command: forward },
            inverse.map(|inv| ClientMessage::EditorCommand { command: inv }),
        );
    }

    /// Emit an `AddMark` command and bind its `RemoveLayer` inverse once the new line has an id.
    pub fn push_add_mark(&mut self, actions: &mut Vec<EditorAction>, fwd: EditorCommand) {
        self.record_pending_add_mark(fwd.clone());
        actions.push(EditorAction::Send(ClientMessage::EditorCommand {
            command: fwd,
        }));
    }

    /// Remove the mark line `id`; undo adds its code back as the last line of the plot.
    pub fn push_remove_mark(&mut self, actions: &mut Vec<EditorAction>, id: u32) {
        let inv = self
            .doc
            .as_ref()
            .and_then(|d| d.marks.iter().find(|m| m.id == id))
            .map(|m| EditorCommand::AddMark { axis_id: m.axis_id, code: m.code.clone() });
        self.push_command(actions, EditorCommand::RemoveLayer { layer_id: id }, inv);
    }

    /// Emit `RemoveInset` with an `AddInset` inverse captured from the current snapshot.
    pub fn push_remove_inset(&mut self, actions: &mut Vec<EditorAction>, id: u32) {
        let inv = self
            .doc
            .as_ref()
            .and_then(|d| d.insets.iter().find(|i| i.id == id))
            .map(|ins| EditorCommand::AddInset {
                axis_id: None,
                bbox: ins.bbox,
                xlimits: ins.xlimits,
                ylimits: ins.ylimits,
            });
        self.push_command(actions, EditorCommand::RemoveInset { id }, inv);
    }

    pub fn can_undo(&self) -> bool {
        !self.undo_stack.is_empty()
    }

    pub fn can_redo(&self) -> bool {
        !self.redo_stack.is_empty()
    }

    pub fn undo(&mut self, actions: &mut Vec<EditorAction>) {
        if let Some((fwd, inv)) = self.undo_stack.pop() {
            self.send(actions, inv.clone());
            match &inv {
                ClientMessage::EditorCommand {
                    command: cmd @ EditorCommand::AddMark { .. },
                } => {
                    self.pending_undo_bind = Some(PendingUndoBind::RestoreMark {
                        inv_add: cmd.clone(),
                    });
                }
                ClientMessage::EditorCommand {
                    command: cmd @ EditorCommand::AddInset { .. },
                } => {
                    self.pending_undo_bind = Some(PendingUndoBind::RestoreInset {
                        inv_add: cmd.clone(),
                    });
                }
                _ => {
                    self.redo_stack.push((fwd, inv));
                }
            }
        }
    }

    pub fn redo(&mut self, actions: &mut Vec<EditorAction>) {
        if let Some((fwd, inv)) = self.redo_stack.pop() {
            self.send(actions, fwd.clone());
            match &fwd {
                ClientMessage::EditorCommand {
                    command: cmd @ EditorCommand::AddMark { .. },
                } => {
                    self.pending_undo_bind = Some(PendingUndoBind::AddMark {
                        fwd: cmd.clone(),
                        clear_redo: false,
                    });
                }
                ClientMessage::EditorCommand {
                    command: cmd @ EditorCommand::AddInset { .. },
                } => {
                    self.pending_undo_bind = Some(PendingUndoBind::AddInset {
                        fwd: cmd.clone(),
                        clear_redo: false,
                    });
                }
                _ => {
                    self.undo_stack.push((fwd, inv));
                    if self.undo_stack.len() > MAX_UNDO_HISTORY {
                        self.undo_stack.remove(0);
                    }
                }
            }
        }
    }
}

/// Change in `doc` the value that `command` sets, such as the checkmark of a layer, so that the panel
/// shows it before Julia has drawn it. After each command, Julia sends the state of the plot, which
/// replaces `doc`: an edit that Julia rejects goes back. An edit that adds, removes or moves a layer,
/// a mark or an inset shows only then, because Julia gives them their ids.
// TODO: the scales, directions, labels and decorations of the axes come from the scene graph, so
// their controls still wait for Julia.
fn show_edit(doc: &mut EditorDocumentSnapshot, command: &EditorCommand) {
    match command {
        EditorCommand::SetLayerVisible { layer_id, visible } => {
            if let Some(l) = layer_mut(doc, *layer_id) {
                l.visible = *visible;
            }
            doc.marks.iter_mut().filter(|m| m.id == *layer_id).for_each(|m| m.visible = *visible);
        }
        EditorCommand::SetLayerPlottype { layer_id, plottype_expr } => {
            if let Some(l) = layer_mut(doc, *layer_id) {
                l.plottype_expr = plottype_expr.clone();
            }
        }
        EditorCommand::SetAnalysis { layer_id, analysis_expr } => {
            if let Some(l) = layer_mut(doc, *layer_id) {
                l.analysis_expr = analysis_expr.clone();
            }
        }
        EditorCommand::SetVisual { layer_id, key, expr } => {
            if let Some(l) = layer_mut(doc, *layer_id) {
                set_entry(&mut l.visual_kwargs, key, Some(expr));
            }
        }
        EditorCommand::RemoveVisual { layer_id, key } => {
            if let Some(l) = layer_mut(doc, *layer_id) {
                set_entry(&mut l.visual_kwargs, key, None);
            }
        }
        EditorCommand::SetMapping { layer_id, role, value_expr, label, transform_expr } => {
            let entry = EditorMappingEntry {
                role: role.clone(),
                value_expr: value_expr.clone(),
                label: label.clone(),
                transform_expr: transform_expr.clone(),
            };
            if let Some(mapping) = mapping_mut(doc, *layer_id) {
                match mapping.iter_mut().find(|e| &e.role == role) {
                    Some(e) => *e = entry,
                    None => mapping.push(entry),
                }
            }
        }
        EditorCommand::RemoveMapping { layer_id, role } => {
            if let Some(mapping) = mapping_mut(doc, *layer_id) {
                mapping.retain(|e| &e.role != role);
            }
        }
        EditorCommand::SetScale { role, key, expr } => {
            if let Some((_, entries)) = doc.scales.iter_mut().find(|(r, _)| r == role) {
                set_entry(entries, key, Some(expr));
            }
        }
        EditorCommand::RemoveScale { role, key: Some(key) } => {
            if let Some((_, entries)) = doc.scales.iter_mut().find(|(r, _)| r == role) {
                set_entry(entries, key, None);
            }
        }
        EditorCommand::SetCoord { key, expr } => set_entry(&mut doc.coords, key, Some(expr)),
        EditorCommand::SetLegend { key, expr } => set_entry(&mut doc.legend, key, Some(expr)),
        EditorCommand::RemoveLegend { key } => set_entry(&mut doc.legend, key, None),
        EditorCommand::SetColorbarAttr { key, expr } => set_entry(&mut doc.colorbar, key, Some(expr)),
        EditorCommand::SetLayoutAttr { key, expr } => set_entry(&mut doc.layout_settings, key, Some(expr)),
        EditorCommand::SetTheme { base, key, expr } => {
            let theme = doc.theme.get_or_insert(EditorThemeSpec { base: None, settings: vec![] });
            theme.base = base.clone();
            if let Some(key) = key {
                set_entry(&mut theme.settings, key, expr.as_ref());
            }
        }
        EditorCommand::SetInspector { show, title, fields, show_coords, digits } => {
            doc.inspector = Some(EditorInspectorSpec {
                show: *show,
                title: title.clone(),
                fields: fields.clone(),
                show_coords: *show_coords,
                digits: *digits,
                has_callback: false,
            });
        }
        _ => {}
    }
}

fn layer_mut(doc: &mut EditorDocumentSnapshot, id: u32) -> Option<&mut EditorLayerSpec> {
    doc.layers.iter_mut().find(|l| l.id == id)
}

/// The mapping of a layer, or of the header, which is the layer `None` or 0.
fn mapping_mut(doc: &mut EditorDocumentSnapshot, layer_id: Option<u32>) -> Option<&mut Vec<EditorMappingEntry>> {
    match layer_id {
        None | Some(0) => Some(&mut doc.header_mapping),
        Some(id) => layer_mut(doc, id).map(|l| &mut l.mapping),
    }
}

/// Give the setting `key` of `entries` the code `expr`, or remove it without one.
fn set_entry(entries: &mut Vec<(String, EditorEntryValue)>, key: &str, expr: Option<&String>) {
    let Some(expr) = expr else {
        return entries.retain(|(k, _)| k != key);
    };
    match entries.iter_mut().find(|(k, _)| k == key) {
        Some((_, value)) => value.expr = expr.clone(),
        None => entries.push((key.to_string(), EditorEntryValue { expr: expr.clone(), is_literal: true })),
    }
}

fn undo_coalesce_key(msg: &ClientMessage) -> Option<String> {
    let ClientMessage::EditorCommand { command } = msg else {
        return None;
    };
    match command {
        EditorCommand::SetVisual { layer_id, key, .. } => Some(format!("vis:{layer_id}:{key}")),
        EditorCommand::SetPlotAttr { plot_id, key, .. } => Some(format!("pattr:{plot_id}:{key}")),
        EditorCommand::SetAxisAttr { axis_id, key, .. } => Some(format!("aattr:{axis_id}:{key}")),
        EditorCommand::SetTheme { key, .. } => {
            Some(format!("theme:{}", key.as_deref().unwrap_or("")))
        }
        EditorCommand::MoveMark { id, handle, .. } => Some(format!("move_mark:{id}:{handle}")),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // A new figure keeps the choices of the user, and drops the plots of the figure before and the
    // row that adds a mapping to them.
    #[test]
    fn next_figure_keeps_the_choices_of_the_user() {
        let mut model = EditorModel::new();
        model.apply_server_message(&ServerMessage::SyncEditorState { state: sample_doc() });
        model.active_tab = EditorTab::Style;
        model.new_mapping = Some((None, "color".into()));
        let next = model.for_next_figure();
        assert_eq!(next.active_tab, EditorTab::Style);
        assert!(next.new_mapping.is_none());
        assert!(next.doc.is_none());
        assert!(next.selected_layer.is_none());
    }

    fn sample_doc() -> EditorDocumentSnapshot {
        EditorDocumentSnapshot {
            revision: 1,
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
                plottype_expr: "Scatter".into(),
                visual_kwargs: vec![(
                    "markersize".into(),
                    wgpu_makie_proto::EditorEntryValue {
                        expr: "8".into(),
                        is_literal: true,
                    },
                )],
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
            code: String::new(),
            error: None,
        }
    }

    #[test]
    fn undo_coalescing_for_repeated_edits() {
        let mut model = EditorModel::new();
        model.doc = Some(sample_doc());
        let mut actions = Vec::new();

        for (prev, next) in [("8", "10"), ("10", "12"), ("12", "14")] {
            model.push_command(
                &mut actions,
                EditorCommand::SetVisual {
                    layer_id: 1,
                    key: "markersize".into(),
                    expr: next.into(),
                },
                Some(EditorCommand::SetVisual {
                    layer_id: 1,
                    key: "markersize".into(),
                    expr: prev.into(),
                }),
            );
        }

        // The panel shows the last edit before Julia sends its state.
        let ms = model
            .doc
            .as_ref()
            .unwrap()
            .layers[0]
            .visual_kwargs
            .iter()
            .find(|(k, _)| k == "markersize")
            .unwrap()
            .1
            .expr
            .as_str();
        assert_eq!(ms, "14");
        assert_eq!(actions.len(), 3);

        // All 3 consecutive slider ticks coalesce into one undo step whose inverse restores "8".
        assert_eq!(model.undo_stack.len(), 1);
        model.undo(&mut actions);
        assert_eq!(actions.len(), 4);
        match &actions[3] {
            EditorAction::Send(ClientMessage::EditorCommand {
                command: EditorCommand::SetVisual { expr, .. },
            }) => assert_eq!(expr, "8"),
            other => panic!("unexpected undo action: {other:?}"),
        }
    }
}
