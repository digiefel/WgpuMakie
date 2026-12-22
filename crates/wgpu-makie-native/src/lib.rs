//! The native viewer of WgpuMakie: it draws the figures of a Julia session, each in a window of
//! its own or offscreen. Julia sends each figure as `ServerMessage`s and gets `ClientMessage`s back,
//! by calling the library `wgpu-makie-library` in its own process.
//!
//! Each figure draws on a thread of its own, its *drawing thread*, which keeps the figure, takes
//! Julia's messages and draws every frame. One winit event loop, the [`Hub`], owns the windows of
//! the process: it passes each window event to the drawing thread of its figure, and does what a
//! drawing thread asks of its window, such as a new title. On macOS the event loop runs only on the
//! main thread, which Julia shares, so a drawing thread never waits for it:
//!
//! ```text
//!   Julia ── wm_send ──────────────────────────▶ drawing thread of figure 1 ──▶ frames of window 1
//!                                                ▲            │
//!   event loop (Hub) ── window events ───────────┘            │ title, size, cursor
//!          ▲  owns window 1, window 2, ...                     ▼
//!          └────────────────────────────────────────── HubEvent::Command
//! ```

use serde_bytes::ByteBuf;
use std::collections::{HashMap, VecDeque};
use std::sync::mpsc::{self, Receiver, RecvTimeoutError, Sender};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use wgpu_makie_editor::{
    draw_canvas_overlays, draw_editor_panel, draw_inline_text_editor, draw_toolbar,
    show_timeline_bar, EditorAction, EditorModel, InlineTextEdit,
};
use wgpu_makie_proto::{
    ClientMessage, EditorCommand, FingerPhase, Fingers, LayoutBlockKind, PointerEventKind,
    ServerMessage,
};
use wgpu_makie_render::{HeadlessRenderer, WgpuRenderer};
use wgpu_makie_scene::{
    element_data_pos, format_tooltip, point_inside_legend, resolve_picked_sample, text_mark_literal,
    CameraController, DirectManipController, InteractionUpdate, SceneGraph, ToolMode, PIXELS_PER_STEP,
    ZOOM_PER_STEP,
};
use winit::application::ApplicationHandler;
use winit::dpi::LogicalSize;
use winit::event::{ElementState, MouseButton, MouseScrollDelta, TouchPhase, WindowEvent};
use winit::event_loop::{ActiveEventLoop, EventLoopProxy};
use winit::keyboard::{Key, NamedKey};
use winit::window::{Window, WindowId};

/// Gives each `ClientMessage` of one figure to Julia, through the queue of its connection.
pub type Outbound = Box<dyn Fn(ClientMessage) + Send>;

/// What reaches the event loop: a figure that Julia opens, with the inbox of its drawing thread, a
/// request of a drawing thread for its window, or the end of a drawing thread, after which the
/// event loop closes the window. `id` tells the figures apart.
pub enum HubEvent {
    Open { id: u64, draw: Sender<DrawInput> },
    Command { id: u64, command: WindowCommand },
    Closed { id: u64 },
}

/// What a drawing thread asks of the window of its figure. Only the event loop may change a window.
pub enum WindowCommand {
    Title(String),
    Size(LogicalSize<u32>),
    Focus,
    Show,
    /// The cursor, the text to copy and the other requests of egui after a frame.
    Platform(egui::PlatformOutput),
}

/// What reaches the drawing thread of a figure: a message of Julia, the window that the event loop
/// made for the figure, an event of that window, or the end of the figure.
pub enum DrawInput {
    Server(ServerMessage),
    Attach(Box<WindowState>, String),
    Window(WindowInput),
    Disconnect,
}

/// An event of a window, with what egui made of it on the event loop: `input` holds the events for
/// egui since the last one, `consumed` says whether egui used the event, and `scale` is the pixels
/// per point of the window.
pub struct WindowInput {
    event: WindowEvent,
    input: egui::RawInput,
    consumed: bool,
    repaint: bool,
    scale: f32,
    /// Where the event loop waits for the frame that follows this event, to show it itself.
    shows: Option<FrameSender>,
}

/// Hands a drawn frame to the event loop. It has no room to store one, so that a frame is either taken
/// or stays with the drawing thread.
type FrameSender = std::sync::mpsc::SyncSender<DrawnFrame>;

/// A frame for the event loop to show, which then drops `shown`: until then the drawing thread waits,
/// since a window can't start a frame before the one before is shown.
struct DrawnFrame {
    queue: wgpu::Queue,
    texture: wgpu::SurfaceTexture,
    shown: Sender<()>,
}

/// The inbox of a figure's drawing thread, for Julia's messages.
pub struct Figure {
    draw: Sender<DrawInput>,
}

impl Figure {
    /// Start the drawing thread of figure `id`, which gives its replies to `out`, and ask the event
    /// loop of `proxy` for its window. Returns `None` if the event loop has ended.
    pub fn open(id: u64, out: Outbound, proxy: EventLoopProxy<HubEvent>) -> Option<Figure> {
        let (draw, inbox) = mpsc::channel();
        proxy.send_event(HubEvent::Open { id, draw: draw.clone() }).ok()?;
        let shell = Shell { id, proxy: proxy.clone() };
        let ended = proxy.clone();
        std::thread::Builder::new()
            .name(format!("wgpu-makie-figure-{id}"))
            .spawn(move || {
                // The thread drops the surface before the event loop closes the window, also after
                // a panic, so that the window ends on the event loop's thread.
                let app = ViewerApp::new(out, shell);
                let _ = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| run_figure(inbox, app)));
                let _ = ended.send_event(HubEvent::Closed { id });
            })
            .ok()?;
        Some(Figure { draw })
    }

    /// Give a message of Julia to the drawing thread. Returns false if the figure has ended.
    pub fn send(&self, msg: ServerMessage) -> bool {
        self.draw.send(DrawInput::Server(msg)).is_ok()
    }
}

impl Drop for Figure {
    // End the drawing thread, which then has the event loop close the window.
    fn drop(&mut self) {
        let _ = self.draw.send(DrawInput::Disconnect);
    }
}

// The event loop as a drawing thread reaches it: by the id of its figure.
struct Shell {
    id: u64,
    proxy: EventLoopProxy<HubEvent>,
}

impl Shell {
    fn command(&self, command: WindowCommand) {
        let _ = self.proxy.send_event(HubEvent::Command { id: self.id, command });
    }
}

// Take the inputs of one figure until it ends: apply all that wait, then draw a frame if one is due.
// Julia's messages that come before the window wait for it, since some of them need its surface.
fn run_figure(inbox: Receiver<DrawInput>, mut app: ViewerApp) {
    let mut early = Vec::new();
    loop {
        let wait = if app.redraw && app.win.is_some() {
            Some(app.layout_due.map_or(Duration::ZERO, |at| at.saturating_duration_since(Instant::now())))
        } else {
            app.deadline().map(|at| at.saturating_duration_since(Instant::now()))
        };
        let first = match wait {
            None => inbox.recv().ok(),
            Some(wait) => match inbox.recv_timeout(wait) {
                Ok(input) => Some(input),
                Err(RecvTimeoutError::Timeout) => None,
                Err(RecvTimeoutError::Disconnected) => break,
            },
        };
        if wait.is_none() && first.is_none() {
            break;
        }
        for input in first.into_iter().chain(inbox.try_iter()) {
            match input {
                DrawInput::Server(msg) if app.win.is_none() => early.push(msg),
                DrawInput::Server(msg) => app.server_message(msg),
                DrawInput::Attach(ws, adapter_info) => {
                    app.attach(*ws, adapter_info);
                    for msg in early.drain(..) {
                        app.server_message(msg);
                    }
                }
                DrawInput::Window(input) => app.window_event(input),
                DrawInput::Disconnect => app.closed = true,
            }
            if app.closed {
                break;
            }
        }
        if app.closed {
            break;
        }
        app.check_deadline();
        let waits = app.layout_due.is_some_and(|at| Instant::now() < at);
        if app.redraw && app.win.is_some() && !waits {
            app.redraw = false;
            app.layout_due = None;
            app.render_frame();
            // Without a frame to show, the event loop stops waiting.
            app.shows = None;
        }
    }
}

/// The pixels per point of the main monitor, or 1 when there is none. Winit gives the monitors
/// only to a running event loop, which the headless viewer does not have.
#[cfg(target_os = "macos")]
fn main_monitor_scale() -> f32 {
    let Some(mtm) = objc2::MainThreadMarker::new() else {
        return 1.0;
    };
    objc2_app_kit::NSScreen::mainScreen(mtm).map_or(1.0, |screen| screen.backingScaleFactor() as f32)
}

// TODO: read the scale of the main monitor on Linux and Windows.
#[cfg(not(target_os = "macos"))]
fn main_monitor_scale() -> f32 {
    1.0
}

/// Draw one figure offscreen, for images and SVG files, until `inbox` ends or Julia closes it.
pub fn run_headless(inbox: Receiver<ServerMessage>, out: Outbound) {
    let mut hr = HeadlessRenderer::new().expect("initialize headless wgpu renderer");
    out(ClientMessage::Ready {
        backend_name: "wgpu-makie-headless".into(),
        adapter_info: "wgpu-headless".into(),
        px_per_unit: main_monitor_scale(),
    });

    let mut graph = SceneGraph::default();
    let mut svg_recording = wgpu_makie_svg::Recording::default();
    while let Ok(msg) = inbox.recv() {
        match msg {
            ServerMessage::Close => break,
            ServerMessage::RequestColorBuffer {
                request_id,
                width,
                height,
                px_per_unit,
            } => {
                graph.px_per_unit = px_per_unit.max(0.5);
                let px_w = ((width as f32) * graph.px_per_unit).round().max(1.0) as u32;
                let px_h = ((height as f32) * graph.px_per_unit).round().max(1.0) as u32;
                let rgba = hr
                    .render_rgba8(&mut graph, px_w, px_h)
                    .expect("offscreen render");
                out(ClientMessage::ColorBufferReply {
                    request_id,
                    width: px_w,
                    height: px_h,
                    rgba: ByteBuf::from(rgba),
                });
            }
            ServerMessage::AddSvgFrame { time } => svg_recording.add(&graph, time),
            ServerMessage::RequestSvg { request_id, duration, interpolate } => {
                let svg = svg_recording.finish(&graph, duration, interpolate);
                out(ClientMessage::SvgReply { request_id, svg });
            }
            ServerMessage::RequestPick {
                request_id,
                x,
                y,
                range,
                sorted,
            } => {
                let px_w = ((graph.size[0].max(1) as f32) * graph.px_per_unit.max(0.5))
                    .round()
                    .max(1.0) as u32;
                let px_h = ((graph.size[1].max(1) as f32) * graph.px_per_unit.max(0.5))
                    .round()
                    .max(1.0) as u32;
                let mut hits = hr
                    .pick(&mut graph, px_w, px_h, x, y, range)
                    .unwrap_or_default();
                if !sorted && hits.len() > 1 {
                    hits.truncate(1);
                }
                out(ClientMessage::PickReply { request_id, hits });
            }
            msg => graph.apply(msg),
        }
    }
}

/// What a drawing thread draws a window with: the surface of the window, the shared GPU device, and
/// the state of egui, with the events for egui that wait for the next frame.
pub struct WindowState {
    surface: wgpu::Surface<'static>,
    device: wgpu::Device,
    queue: wgpu::Queue,
    // The lock of the shared device, held by every drawing thread while it submits work or
    // configures its surface: see `Gpu::submitting`.
    submitting: Arc<Mutex<()>>,
    surface_config: wgpu::SurfaceConfiguration,
    /// The width and height of the window, in points.
    size_pts: [f32; 2],
    renderer: WgpuRenderer,
    egui_ctx: egui::Context,
    egui_renderer: egui_wgpu::Renderer,
    // The last input of egui, whose screen size and other fields the next frame keeps, and its
    // events that wait for the next frame.
    egui_input: egui::RawInput,
    egui_events: Vec<egui::Event>,
    start: Instant,
    scale: f32,
    last_frame: Instant,
    // When the window drew each frame of the last second.
    drawn: VecDeque<Instant>,
}

impl WindowState {
    // Keep the input of an event for the next frame.
    fn add_input(&mut self, mut input: egui::RawInput) {
        self.egui_events.append(&mut input.events);
        self.egui_input = input;
    }

    // The input of egui for a frame: the events since the last frame, at the current time.
    fn take_input(&mut self) -> egui::RawInput {
        let mut input = self.egui_input.clone();
        input.events = std::mem::take(&mut self.egui_events);
        input.time = Some(self.start.elapsed().as_secs_f64());
        input
    }
}

/// The window of one figure, with what it needs to draw the figure and to follow the mouse.
pub struct ViewerApp {
    out: Outbound,
    shell: Shell,
    // Whether the next turn of the drawing thread draws a frame.
    redraw: bool,
    // Set when Julia closes the figure or the user closes its window: the hub then drops it.
    closed: bool,
    win: Option<WindowState>,
    graph: SceneGraph,
    svg_recording: wgpu_makie_svg::Recording,
    camera_ctrl: CameraController,
    manip: DirectManipController,
    editor: EditorModel,
    pointer_unitless: [f64; 2],
    buttons_mask: u8,
    mods_mask: u8,
    hover_tooltip: Option<String>,
    hover_anchor_px: Option<[f32; 2]>,
    last_pick_time: Instant,
    last_edit_click: Option<(Instant, [f64; 2])>,
    left_down_pos: Option<[f64; 2]>,
    plot_rect_pts: egui::Rect,
    last_sent_plot_size: [u32; 2],
    interaction_seq: u64,
    window_shown: bool,
    last_resize_send: Instant,
    resize_in_flight: bool,
    pending_resize_deadline: Option<Instant>,
    /// Until this time, the frame of a new size waits for its layout.
    layout_due: Option<Instant>,
    /// Set while the event loop waits for the next frame.
    shows: Option<FrameSender>,
}

/// How long the edge of a window waits at most for the frame of its new size.
const FRAME_WAIT: Duration = Duration::from_millis(100);

// The size of the figure that fills `rect`, in points.
fn plot_size(rect: egui::Rect) -> [u32; 2] {
    [rect.width(), rect.height()].map(|side| side.round().max(64.0) as u32)
}

/// How long the frame of a new size waits for Julia's layout. After that, the figure draws the old
/// layout in the new size.
const LAYOUT_WAIT: Duration = Duration::from_millis(50);

impl ViewerApp {
    fn new(out: Outbound, shell: Shell) -> Self {
        Self {
            out,
            shell,
            redraw: false,
            closed: false,
            win: None,
            graph: SceneGraph {
                px_per_unit: 1.0,
                size: [900, 600],
                editor_visible: false,
                ..Default::default()
            },
            svg_recording: Default::default(),
            camera_ctrl: CameraController::default(),
            manip: DirectManipController::default(),
            editor: EditorModel::new(),
            pointer_unitless: [0.0, 0.0],
            buttons_mask: 0,
            mods_mask: 0,
            hover_tooltip: None,
            hover_anchor_px: None,
            last_pick_time: Instant::now(),
            last_edit_click: None,
            left_down_pos: None,
            plot_rect_pts: egui::Rect::from_min_size(
                egui::pos2(0.0, 40.0),
                egui::vec2(900.0, 560.0),
            ),
            last_sent_plot_size: [0, 0],
            interaction_seq: 0,
            window_shown: false,
            last_resize_send: Instant::now(),
            resize_in_flight: false,
            pending_resize_deadline: None,
            layout_due: None,
            shows: None,
        }
    }

    fn send(&self, msg: ClientMessage) {
        (self.out)(msg);
    }

    /// Forget the figure shown, its gestures and its editor, as a new figure starts. The window,
    /// the GPU device and the pipelines stay, so the next figure shows at once.
    fn forget_figure(&mut self) {
        self.camera_ctrl = CameraController::default();
        self.manip = DirectManipController::default();
        self.editor = EditorModel::new();
        self.svg_recording = Default::default();
        self.clear_hover();
        self.left_down_pos = None;
        self.last_edit_click = None;
        self.interaction_seq = 0;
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

    fn handle_interaction_update(&mut self, upd: InteractionUpdate) {
        match upd {
            InteractionUpdate::None => {}
            InteractionUpdate::Camera3D(scene_id, eyeposition, lookat, upvector, fov) => {
                self.interaction_seq += 1;
                let seq = self.interaction_seq;
                self.graph.local_cam3d_seq.insert(scene_id, seq);
                self.send(ClientMessage::Camera3DChanged {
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

    fn clear_hover(&mut self) {
        self.hover_tooltip = None;
        self.hover_anchor_px = None;
        self.editor.hovered_sample = None;
    }

    fn update_hover_tooltip(&mut self) {
        if !self.editor.show_inspector_dock {
            self.clear_hover();
            return;
        }
        if self.last_pick_time.elapsed().as_millis() < 16 {
            return;
        }
        self.last_pick_time = Instant::now();
        let Some(ws) = &mut self.win else {
            return;
        };
        let px_w = ws.surface_config.width;
        let px_h = ws.surface_config.height;
        let x = self.pointer_unitless[0].round() as i32;
        let y = self.pointer_unitless[1].round() as i32;
        let Ok(hits) = ws
            .renderer
            .pick_region(&ws.device, &ws.queue, &mut self.graph, px_w, px_h, x, y, 5)
        else {
            self.clear_hover();
            return;
        };
        let Some(&(plot_id, raw_elem_idx)) = hits.first() else {
            self.clear_hover();
            return;
        };
        let resolved = resolve_picked_sample(&self.graph, plot_id, raw_elem_idx, self.pointer_unitless);
        let Some(entry) = self.graph.plots.get(&plot_id) else {
            self.clear_hover();
            return;
        };
        let is_3d = self.graph.is_3d_scene(entry.payload.scene_id);
        let (elem_idx, pos, anchor_px) = if let Some((idx, dpos, px)) = resolved {
            self.editor.hovered_sample = Some((plot_id, idx, dpos));
            (idx, dpos, px)
        } else {
            self.editor.hovered_sample = None;
            (
                raw_elem_idx,
                [self.pointer_unitless[0], self.pointer_unitless[1], 0.0],
                [self.pointer_unitless[0] as f32, self.pointer_unitless[1] as f32],
            )
        };
        self.hover_anchor_px = Some(anchor_px);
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
                self.send(ClientMessage::EditorCommand {
                    command: EditorCommand::RequestCustomTooltip {
                        plot_id,
                        element_index: elem_idx,
                        pos,
                    },
                });
            }
        }
    }

    fn render_frame(&mut self) {
        let Some(ws) = &mut self.win else {
            return;
        };
        let submitting = ws.submitting.clone();
        let _submitting = submitting.lock().unwrap_or_else(|e| e.into_inner());
        let now = Instant::now();
        let dt = now.duration_since(ws.last_frame).as_secs_f32().max(1e-4);
        ws.last_frame = now;
        ws.drawn.push_back(now);
        while ws.drawn.front().is_some_and(|&at| now - at >= Duration::from_secs(1)) {
            ws.drawn.pop_front();
        }

        if let Some(EditorAction::Send(msg)) = self.editor.step_playback(dt as f64) {
            (self.out)(msg);
        }
        let mut needs_redraw = self.editor.is_timeline_playing();

        #[cfg(target_os = "macos")]
        show_with_window(&ws.surface, self.shows.is_some());
        let frame = match ws.surface.get_current_texture() {
            wgpu::CurrentSurfaceTexture::Success(tex)
            | wgpu::CurrentSurfaceTexture::Suboptimal(tex) => tex,
            wgpu::CurrentSurfaceTexture::Outdated | wgpu::CurrentSurfaceTexture::Lost => {
                ws.surface.configure(&ws.device, &ws.surface_config);
                return;
            }
            _ => return,
        };
        let color_view = frame
            .texture
            .create_view(&wgpu::TextureViewDescriptor::default());
        let w = ws.surface_config.width.max(1);
        let h = ws.surface_config.height.max(1);
        let scale = ws.scale;
        self.graph.px_per_unit = scale;

        let raw_input = ws.take_input();
        let mut editor_actions: Vec<EditorAction> = Vec::new();
        let fps = ws.drawn.len();
        let mut central_rect = self.plot_rect_pts;
        let pixels_per_point = ws.egui_ctx.pixels_per_point().max(0.5);

        let full_output = ws.egui_ctx.run_ui(raw_input, |ui| {
            if !self.graph.toolbar_hidden {
                egui::Panel::top("wgpu_makie_top").show(ui, |ui| {
                    editor_actions.extend(draw_toolbar(ui, &mut self.editor, &self.graph, fps));
                });
            } else if self.editor.show_fps {
                egui::Area::new(egui::Id::unique("wgpu_makie_fps"))
                    .anchor(egui::Align2::RIGHT_BOTTOM, [-4.0, -4.0])
                    .interactable(false)
                    .show(ui.ctx(), |ui| {
                        egui::Frame::popup(ui.style()).show(ui, |ui| {
                            ui.label(egui::RichText::new(format!("{fps:3} FPS")).small().monospace());
                        });
                    });
            }
            if !self.editor.show_inspector_dock {
                self.hover_tooltip = None;
                self.hover_anchor_px = None;
                self.editor.hovered_sample = None;
            }

            if self.graph.editor_visible {
                egui::Panel::right("wgpu_makie_editor")
                    .resizable(true)
                    .default_size(268.0)
                    .min_size(225.0)
                    .max_size(420.0)
                    .show(ui, |ui| {
                        editor_actions.extend(draw_editor_panel(ui, &mut self.editor, &mut self.graph));
                    });
            }

            editor_actions.extend(show_timeline_bar(ui, &mut self.editor));

            central_rect = ui.available_rect_before_wrap();
            draw_canvas_overlays(ui.ctx(), &self.graph, &self.manip, &self.editor, central_rect);
            editor_actions.extend(draw_inline_text_editor(
                ui.ctx(),
                &self.graph,
                &mut self.editor,
                central_rect,
            ));

            // Hover tooltip anchored to central plot pane
            let scale_to_pts = self.graph.px_per_unit / pixels_per_point;
            if self.editor.show_inspector_dock {
                if let Some(tip) = &self.hover_tooltip {
                    let anchor = self.hover_anchor_px.unwrap_or([
                        self.pointer_unitless[0] as f32,
                        self.pointer_unitless[1] as f32,
                    ]);
                    let px = (central_rect.min.x + anchor[0] * scale_to_pts + 14.0)
                        .clamp(central_rect.min.x + 4.0, (central_rect.max.x - 150.0).max(central_rect.min.x + 4.0));
                    let py = (central_rect.max.y - anchor[1] * scale_to_pts - 14.0)
                        .clamp(central_rect.min.y + 4.0, (central_rect.max.y - 60.0).max(central_rect.min.y + 4.0));
                    egui::Area::new(egui::Id::unique("wgpu_makie_hover_tooltip"))
                        .fixed_pos(egui::pos2(px, py))
                        .interactable(false)
                        .order(egui::Order::Tooltip)
                        .show(ui.ctx(), |ui| {
                            ui.style_mut().wrap_mode = Some(egui::TextWrapMode::Extend);
                            egui::Frame::popup(ui.style()).show(ui, |ui| {
                                for (i, line) in tip.lines().enumerate() {
                                    if i == 0 {
                                        ui.strong(line);
                                    } else {
                                        ui.monospace(line);
                                    }
                                }
                            });
                        });
                }
            }
        });

        self.plot_rect_pts = central_rect;
        let win_h_pts = (h as f32) / pixels_per_point;
        let ox = (central_rect.min.x * pixels_per_point).round().max(0.0);
        let oy_top = (central_rect.min.y * pixels_per_point).round().max(0.0);
        let oy_bottom = ((win_h_pts - central_rect.max.y) * pixels_per_point)
            .round()
            .max(0.0);
        let clip_w_px = (central_rect.width() * pixels_per_point).round().max(0.0);
        let clip_h_px = (central_rect.height() * pixels_per_point).round().max(0.0);
        let rise = (self.graph.rise(central_rect.height()) * pixels_per_point).round();
        ws.renderer.set_plot_offset_px([ox, oy_bottom + rise]);
        ws.renderer
            .set_plot_clip_rect_px(Some([ox, oy_top, clip_w_px, clip_h_px]));

        let asks = self.window_shown && self.last_sent_plot_size != plot_size(self.plot_rect_pts);
        if !asks {
            self.pending_resize_deadline = None;
        }

        if full_output
            .viewport_output
            .values()
            .any(|v| v.repaint_delay.is_zero())
        {
            needs_redraw = true;
        }
        ws.renderer
            .prepare(&ws.device, &ws.queue, &mut self.graph, w, h);

        self.shell.command(WindowCommand::Platform(full_output.platform_output));

        let screen_desc = egui_wgpu::ScreenDescriptor {
            size_in_pixels: [w, h],
            pixels_per_point: ws.egui_ctx.pixels_per_point(),
        };
        let mut textures_delta = full_output.textures_delta;
        let tris = ws
            .egui_ctx
            .tessellate(full_output.shapes, full_output.pixels_per_point);
        for (id, deltas) in textures_delta.set.drain() {
            for delta in &deltas {
                ws.egui_renderer
                    .update_texture(&ws.device, &ws.queue, id, delta);
            }
        }

        let mut encoder = ws.device.create_command_encoder(&Default::default());
        let bg = root_clear_color(&self.graph);
        ws.renderer
            .encode_render_pass(&mut encoder, &color_view, &self.graph, w, h, bg);

        let extra_cmds = ws.egui_renderer.update_buffers(
            &ws.device,
            &ws.queue,
            &mut encoder,
            &tris,
            &screen_desc,
        );
        {
            let rpass = encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
                label: Some("egui_overlay_pass"),
                color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                    view: &color_view,
                    depth_slice: None,
                    resolve_target: None,
                    ops: wgpu::Operations {
                        load: wgpu::LoadOp::Load,
                        store: wgpu::StoreOp::Store,
                    },
                })],
                depth_stencil_attachment: None,
                ..Default::default()
            });
            let mut rpass_static = rpass.forget_lifetime();
            ws.egui_renderer
                .render(&mut rpass_static, &tris, &screen_desc);
        }
        for id in textures_delta.free.drain() {
            ws.egui_renderer.free_texture(&id);
        }
        let mut cmd_bufs = extra_cmds;
        cmd_bufs.push(encoder.finish());
        ws.queue.submit(cmd_bufs);
        match self.shows.take() {
            None => ws.queue.present(frame),
            Some(shows) => {
                let (shown, wait) = std::sync::mpsc::channel();
                match shows.send(DrawnFrame { queue: ws.queue.clone(), texture: frame, shown }) {
                    // An error means that the event loop has dropped `shown`.
                    Ok(()) => drop(wait.recv()),
                    Err(std::sync::mpsc::SendError(frame)) => {
                        frame.queue.present(frame.texture);
                        // This thread has no event loop that would hand its changes to macOS.
                        #[cfg(target_os = "macos")]
                        objc2_quartz_core::CATransaction::flush();
                    }
                }
            }
        }

        let mut copy_text: Option<String> = None;
        for act in editor_actions {
            match act {
                EditorAction::ToggleEditor => {
                    self.graph.editor_visible = !self.graph.editor_visible;
                    if !self.graph.editor_visible {
                        self.close_editor_interactions();
                    }
                    self.resize_in_flight = false;
                    self.pending_resize_deadline = None;
                    needs_redraw = true;
                    self.send(ClientMessage::EditorVisibilityChanged {
                        visible: self.graph.editor_visible,
                    });
                }
                EditorAction::CopyToClipboard(text) => {
                    copy_text = Some(text);
                }
                EditorAction::Send(msg) => {
                    if let ClientMessage::PlotVisibilityChanged { plot_id, visible } = &msg {
                        if let Some(entry) = self.graph.plots.get_mut(plot_id) {
                            entry.payload.visible = *visible;
                        }
                    }
                    self.send(msg);
                }
            }
        }
        if let Some(text) = copy_text {
            if let Some(ws) = &self.win {
                ws.egui_ctx.copy_text(text);
            }
        }
        if asks {
            self.ask_layout();
        }
        if needs_redraw {
            self.redraw = true;
        }
    }
}

// When a window has a new size, macOS shows its last frame until the next one is ready. By default it
// stretches that frame to the new size, so everything in it would move up and down during a resize.
// Instead, the frame stays at the top left:
//
//     last frame    default            here
//     ┌──────┐      ┌─────────┐        ┌──────┬──┐
//     │ text │      │         │        │ text │  │
//     └──────┘      │  text   │        ├──────┘  │
//                   └─────────┘        └─────────┘
#[cfg(target_os = "macos")]
fn hang_from_top_left(surface: &wgpu::Surface<'static>) {
    use objc2_quartz_core::{kCAGravityBottomLeft, kCAGravityTopLeft};
    // SAFETY: `as_hal` gives nothing unless Metal draws the surface, and the two names are constants.
    unsafe {
        if let Some(surface) = surface.as_hal::<wgpu::hal::api::Metal>() {
            let layer = surface.render_layer().lock();
            // Core Animation calls the edge with the larger y the top. The view of winit counts y down.
            let flipped = layer.contentsAreFlipped();
            layer.setContentsGravity(if flipped { kCAGravityBottomLeft } else { kCAGravityTopLeft });
        }
    }
}

// Let macOS show the next frame of `surface` together with the changes that the main thread makes to the
// window, or as soon as the frame is ready.
#[cfg(target_os = "macos")]
fn show_with_window(surface: &wgpu::Surface<'static>, with_window: bool) {
    // SAFETY: `as_hal` gives nothing unless Metal draws the surface.
    if let Some(surface) = unsafe { surface.as_hal::<wgpu::hal::api::Metal>() } {
        let layer = surface.render_layer().lock();
        if layer.presentsWithTransaction() != with_window {
            layer.setPresentsWithTransaction(with_window);
        }
    }
}

// Make the window of a figure, hidden until its first scene, and what its drawing thread draws it
// with. Returns the window, the state of egui that stays with it on the event loop, and the
// adapter of the GPU.
fn open_window(
    event_loop: &ActiveEventLoop,
    gpu: &mut Option<Gpu>,
) -> (Arc<Window>, egui_winit::State, WindowState, String) {
    let attrs = Window::default_attributes()
        .with_title("")
        .with_visible(false)
        .with_inner_size(LogicalSize::new(900, 600));
    let window = Arc::new(event_loop.create_window(attrs).expect("create window"));

    if gpu.is_none() {
        *gpu = Gpu::new(event_loop);
    }
    let shared = gpu.as_mut().expect("request a wgpu adapter and device");
    let surface = shared
        .instance
        .create_surface(window.clone())
        .expect("create surface");
    #[cfg(target_os = "macos")]
    hang_from_top_left(&surface);
    // The adapter of the shared device may not reach this window, on a computer with two GPUs.
    if !shared.adapter.is_surface_supported(&surface) {
        panic!("the GPU device of WgpuMakie cannot draw into this window");
    }
    let (adapter, device, queue) = (&shared.adapter, shared.device.clone(), shared.queue.clone());
    let submitting = shared.submitting.clone();
    let info = adapter.get_info();

    let caps = surface.get_capabilities(adapter);
    let color_format = caps
        .formats
        .iter()
        .copied()
        .find(|f| !f.is_srgb())
        .unwrap_or(caps.formats[0]);
    let phys = window.inner_size();
    let surface_config = wgpu::SurfaceConfiguration {
        usage: wgpu::TextureUsages::RENDER_ATTACHMENT,
        format: color_format,
        color_space: wgpu::SurfaceColorSpace::Auto,
        width: phys.width.max(1),
        height: phys.height.max(1),
        present_mode: wgpu::PresentMode::AutoVsync,
        desired_maximum_frame_latency: 2,
        alpha_mode: caps.alpha_modes[0],
        view_formats: vec![],
    };
    {
        let _submitting = submitting.lock().unwrap_or_else(|e| e.into_inner());
        surface.configure(&device, &surface_config);
    }

    let scale = window.scale_factor() as f32;
    let renderer = WgpuRenderer::with_pipelines(&device, &queue, shared.pipelines(color_format));
    let egui_ctx = egui::Context::default();
    let mut egui_state = egui_winit::State::new(
        egui_ctx.clone(),
        egui::ViewportId::ROOT,
        window.as_ref(),
        Some(scale),
        None,
        None,
    );
    let egui_renderer = egui_wgpu::Renderer::new(
        &device,
        color_format,
        egui_wgpu::RendererOptions::default(),
    );
    let egui_input = egui_state.take_egui_input(&window);
    let size_pts = [surface_config.width, surface_config.height].map(|side| side as f32 / scale);
    let ws = WindowState {
        size_pts,
        surface,
        device,
        queue,
        submitting,
        surface_config,
        renderer,
        egui_ctx,
        egui_renderer,
        egui_input,
        egui_events: Vec::new(),
        start: Instant::now(),
        scale,
        last_frame: Instant::now(),
        drawn: VecDeque::new(),
    };
    (window, egui_state, ws, format!("{} ({:?})", info.name, info.backend))
}

impl ViewerApp {
    // Take the window that the event loop made, and tell Julia that the figure is ready.
    fn attach(&mut self, ws: WindowState, adapter_info: String) {
        self.graph.px_per_unit = ws.scale;
        let px_per_unit = ws.scale;
        self.win = Some(ws);
        self.send(ClientMessage::Ready {
            backend_name: "wgpu-makie-native".into(),
            adapter_info,
            px_per_unit,
        });
    }

    fn server_message(&mut self, msg: ServerMessage) {
        match msg {
            ServerMessage::Close => {
                self.closed = true;
            }
            ServerMessage::RequestColorBuffer {
                request_id,
                width,
                height,
                px_per_unit,
            } => {
                if let Some(ws) = &mut self.win {
                    let prev_ppu = self.graph.px_per_unit;
                    self.graph.px_per_unit = px_per_unit.max(0.5);
                    let px_w = ((width as f32) * self.graph.px_per_unit).round().max(1.0) as u32;
                    let px_h = ((height as f32) * self.graph.px_per_unit).round().max(1.0) as u32;
                    if let Ok(rgba) =
                        ws.renderer
                            .render_to_rgba8(&ws.device, &ws.queue, &mut self.graph, px_w, px_h)
                    {
                        self.send(ClientMessage::ColorBufferReply {
                            request_id,
                            width: px_w,
                            height: px_h,
                            rgba: ByteBuf::from(rgba),
                        });
                    }
                    self.graph.px_per_unit = prev_ppu;
                }
            }
            ServerMessage::AddSvgFrame { time } => {
                self.svg_recording.add(&self.graph, time);
            }
            ServerMessage::RequestSvg { request_id, duration, interpolate } => {
                let svg = self.svg_recording.finish(&self.graph, duration, interpolate);
                self.send(ClientMessage::SvgReply { request_id, svg });
            }
            ServerMessage::RequestPick {
                request_id,
                x,
                y,
                range,
                sorted,
            } => {
                if let Some(ws) = &mut self.win {
                    let mut hits = ws
                        .renderer
                        .pick_region(
                            &ws.device,
                            &ws.queue,
                            &mut self.graph,
                            ws.surface_config.width,
                            ws.surface_config.height,
                            x,
                            y,
                            range,
                        )
                        .unwrap_or_default();
                    if !sorted && hits.len() > 1 {
                        hits.truncate(1);
                    }
                    self.send(ClientMessage::PickReply { request_id, hits });
                }
            }
            msg => {
                if let ServerMessage::Hello { title, size, .. } = &msg {
                    self.forget_figure();
                    // A new figure in a window that is open already comes to the front, as the
                    // window of a new viewer does.
                    if self.window_shown {
                        self.shell.command(WindowCommand::Focus);
                    }
                    self.shell.command(WindowCommand::Title(title.clone()));
                    let extra_h = 30;
                    self.shell.command(WindowCommand::Size(LogicalSize::new(
                        size[0].max(320),
                        size[1].max(240) + extra_h,
                    )));
                    self.last_sent_plot_size = [size[0].max(64), size[1].max(64)];
                }
                if matches!(&msg, ServerMessage::SetEditorVisible { .. }) {
                    self.resize_in_flight = false;
                    self.pending_resize_deadline = None;
                }
                let mut answers = false;
                if matches!(
                    &msg,
                    ServerMessage::Batch { .. }
                        | ServerMessage::UpsertScene { .. }
                        | ServerMessage::UpsertLayoutMeta { .. }
                ) {
                    answers = true;
                }
                let is_sync_editor = matches!(&msg, ServerMessage::SyncEditorState { .. });
                let is_editor_off = matches!(&msg, ServerMessage::SetEditorVisible { visible: false });
                if let ServerMessage::LayoutPreview { seq, layouts } = msg {
                    if let Some(next) = self.manip.on_layout_preview(seq, layouts) {
                        self.send(next);
                    }
                } else if !self.editor.apply_server_message(&msg) {
                    self.graph.apply(msg);
                }
                let laid_out = self.graph.root_size().map(|size| size.map(|side| side.round() as u32));
                if answers && self.resize_in_flight && laid_out == Some(self.last_sent_plot_size) {
                    self.resize_in_flight = false;
                    self.pending_resize_deadline = None;
                    // The frame waits no longer, unless the window has another size by now.
                    if self.last_sent_plot_size == plot_size(self.plot_rect_pts) {
                        self.layout_due = None;
                    } else {
                        self.ask_layout();
                    }
                }
                if is_editor_off {
                    self.close_editor_interactions();
                }
                if is_sync_editor && self.editor.pending_edit_newest_text {
                    self.editor.pending_edit_newest_text = false;
                    if let Some(doc) = &self.editor.doc {
                        // Open the text of the newest mark that has one, at its place.
                        let newest = doc
                            .marks
                            .iter()
                            .filter_map(|m| text_mark_literal(&m.code).map(|(_, text)| (m.id, text)))
                            .max_by_key(|(id, _)| *id);
                        if let Some((id, text)) = newest {
                            let handles = self.manip.compute_handles(&self.graph, Some(doc));
                            if let Some(h) = handles.iter().find(|h| h.mark_id == id && h.handle == "place") {
                                self.editor.selected_mark = Some(id);
                                self.editor.inline_edit_mark = Some(InlineTextEdit {
                                    mark_id: id,
                                    draft: text.clone(),
                                    orig_text: text,
                                    anchor_px: h.pos_px,
                                    needs_focus: true,
                                });
                            }
                        }
                    }
                }
                if let Some(ws) = &self.win {
                    self.graph.px_per_unit = ws.scale;
                    if !self.window_shown && !self.graph.scenes.is_empty() {
                        self.window_shown = true;
                        self.shell.command(WindowCommand::Show);
                    }
                    self.redraw = true;
                }
            }
        }
    }

    fn window_event(&mut self, input: WindowInput) {
        let WindowInput { event, input, consumed, repaint, scale, shows } = input;
        if shows.is_some() {
            self.shows = shows;
        }
        // egui asks for a frame also after these two, which change nothing in a window.
        let changes_nothing = matches!(event, WindowEvent::Moved(_) | WindowEvent::CursorEntered { .. });
        let mut request_redraw = repaint && !changes_nothing;
        if let Some(ws) = &mut self.win {
            ws.add_input(input);
            ws.scale = scale;
        }

        match event {
            WindowEvent::CloseRequested => {
                self.send(ClientMessage::WindowClosed);
                self.closed = true;
            }
            WindowEvent::Resized(new_size) => {
                if let Some(ws) = &mut self.win {
                    let w = new_size.width.max(1);
                    let h = new_size.height.max(1);
                    ws.surface_config.width = w;
                    ws.surface_config.height = h;
                    {
                        let _submitting = ws.submitting.lock().unwrap_or_else(|e| e.into_inner());
                        ws.surface.configure(&ws.device, &ws.surface_config);
                    }
                    self.graph.px_per_unit = scale;
                    self.redraw = true;
                    // The bars around the figure keep their size, so the figure takes the difference.
                    let new = [w as f32 / scale, h as f32 / scale];
                    let old = std::mem::replace(&mut ws.size_pts, new);
                    self.plot_rect_pts.max += egui::vec2(new[0] - old[0], new[1] - old[1]);
                    if self.window_shown {
                        self.ask_layout();
                    }
                }
            }
            WindowEvent::ScaleFactorChanged { .. } => {
                self.graph.px_per_unit = scale;
                self.redraw = true;
            }
            WindowEvent::Focused(false) | WindowEvent::CursorLeft { .. } => {
                self.buttons_mask = 0;
                self.left_down_pos = None;
                self.camera_ctrl.cancel();
                self.manip.cancel_drag();
                self.clear_hover();
                request_redraw = true;
            }
            WindowEvent::ModifiersChanged(mods) => {
                let s = mods.state();
                self.mods_mask = (u8::from(s.shift_key()))
                    | (u8::from(s.control_key() || s.super_key()) << 1)
                    | (u8::from(s.alt_key()) << 2);
            }
            WindowEvent::KeyboardInput { event, .. } => {
                let pressed = event.state == ElementState::Pressed;
                if pressed && !consumed {
                    match &event.logical_key {
                        Key::Named(NamedKey::Escape) => {
                            self.camera_ctrl.cancel();
                            self.manip.cancel_drag();
                            self.editor.tool_mode = ToolMode::Navigate;
                            request_redraw = true;
                        }
                        Key::Named(NamedKey::Delete) | Key::Named(NamedKey::Backspace) => {
                            if self.graph.editor_visible {
                                if let Some(id) = self.editor.selected_mark.take() {
                                    let mut acts = Vec::new();
                                    self.editor.push_remove_mark(&mut acts, id);
                                    for act in acts {
                                        if let EditorAction::Send(m) = act {
                                            self.send(m);
                                        }
                                    }
                                    request_redraw = true;
                                }
                            }
                        }
                        Key::Character(c)
                            if (self.mods_mask & 0b0010) != 0
                                && (c.eq_ignore_ascii_case("z") || c.eq_ignore_ascii_case("y")) =>
                        {
                            let mut acts = Vec::new();
                            if c.eq_ignore_ascii_case("y") || (self.mods_mask & 0b0001) != 0 {
                                self.editor.redo(&mut acts);
                            } else {
                                self.editor.undo(&mut acts);
                            }
                            for act in acts {
                                if let EditorAction::Send(msg) = act {
                                    if let ClientMessage::PlotVisibilityChanged { plot_id, visible } = &msg {
                                        if let Some(entry) = self.graph.plots.get_mut(plot_id) {
                                            entry.payload.visible = *visible;
                                        }
                                    }
                                    self.send(msg);
                                }
                            }
                            request_redraw = true;
                        }
                        _ => {}
                    }
                }
                if !consumed {
                    let key_name = match &event.logical_key {
                        Key::Character(c) => c.to_string(),
                        Key::Named(NamedKey::Space) => "Space".into(),
                        Key::Named(NamedKey::Enter) => "Enter".into(),
                        Key::Named(NamedKey::Escape) => "Escape".into(),
                        _ => format!("{:?}", event.logical_key),
                    };
                    self.send(ClientMessage::KeyEvent {
                        key: key_name,
                        pressed,
                        modifiers: self.mods_mask,
                        text: event.text.map(|t| t.to_string()),
                    });
                }
            }
            WindowEvent::CursorMoved { .. } if consumed => {
                if self.hover_tooltip.is_some() || self.editor.hovered_sample.is_some() {
                    self.clear_hover();
                    request_redraw = true;
                }
            }
            WindowEvent::CursorMoved { position, .. } if !consumed => {
                if self.win.is_some() {
                    let ppu = self.graph.px_per_unit.max(0.5) as f64;
                    let px_pts = position.x / ppu;
                    let py_pts = position.y / ppu;
                    let ux = px_pts - (self.plot_rect_pts.min.x as f64);
                    let uy = (self.plot_rect_pts.max.y as f64) - py_pts;
                    self.pointer_unitless = [ux, uy];
                    if self.manip.active_drag.is_some() {
                        self.clear_hover();
                        let mo = self.manip.on_pointer_move(
                            &self.graph,
                            self.editor.doc.as_ref(),
                            self.pointer_unitless,
                        );
                        if let Some(br) = mo.brush {
                            self.editor.brush = Some(br);
                        }
                        for msg in mo.messages {
                            self.send(msg);
                        }
                    } else if self.editor.tool_mode == ToolMode::Navigate {
                        let upd = self
                            .camera_ctrl
                            .on_pointer_move(&mut self.graph, self.pointer_unitless);
                        self.handle_interaction_update(upd);
                        let dragging = self.camera_ctrl.gesture_3d.is_some();
                        if dragging {
                            self.clear_hover();
                        } else {
                            self.update_hover_tooltip();
                            self.send(ClientMessage::PointerEvent {
                                x: ux,
                                y: uy,
                                buttons: self.buttons_mask,
                                modifiers: self.mods_mask,
                                kind: PointerEventKind::Move,
                                scroll: [0.0, 0.0],
                                fingers: None,
                            });
                        }
                    } else {
                        self.clear_hover();
                    }
                    request_redraw = true;
                }
            }
            WindowEvent::MouseInput { state, button, .. } if !consumed || state == ElementState::Released => {
                let btn = match button {
                    MouseButton::Left => 0u8,
                    MouseButton::Right => 1u8,
                    MouseButton::Middle => 2u8,
                    _ => 3u8,
                };
                if btn < 3 {
                    let bit = 1u8 << btn;
                    if consumed && state == ElementState::Released {
                        self.buttons_mask &= !bit;
                        self.left_down_pos = None;
                        self.camera_ctrl.cancel();
                        self.manip.cancel_drag();
                    } else if state == ElementState::Pressed {
                        self.buttons_mask |= bit;
                        let mut handled_by_manip = false;
                        if self.editor.tool_mode != ToolMode::Navigate && btn == 0 {
                            let mo = self.manip.on_pointer_down(
                                &self.graph,
                                self.editor.doc.as_ref(),
                                self.editor.tool_mode,
                                self.pointer_unitless,
                                btn,
                            );
                            if mo.selected_mark.is_some() {
                                self.editor.selected_mark = mo.selected_mark;
                            }
                            for msg in mo.messages {
                                self.send(msg);
                            }
                            handled_by_manip = true;
                        } else if self.graph.editor_visible
                            && self.editor.tool_mode == ToolMode::Navigate
                            && btn == 0
                            && (self.mods_mask & 0b0010) == 0
                        {
                            let is_edit_dbl = self.last_edit_click.is_some_and(|(t, p)| {
                                t.elapsed().as_millis() <= 400
                                    && (p[0] - self.pointer_unitless[0])
                                        .hypot(p[1] - self.pointer_unitless[1])
                                        <= 8.0
                            });
                            if is_edit_dbl {
                                self.last_edit_click = None;
                                if let Some((id, txt, anchor_px)) = self.manip.hit_text_mark(
                                    &self.graph,
                                    self.editor.doc.as_ref(),
                                    self.pointer_unitless,
                                ) {
                                    self.manip.cancel_drag();
                                    self.editor.selected_mark = Some(id);
                                    self.editor.inline_edit_mark = Some(InlineTextEdit {
                                        mark_id: id,
                                        draft: txt.clone(),
                                        orig_text: txt,
                                        anchor_px,
                                        needs_focus: true,
                                    });
                                    handled_by_manip = true;
                                }
                            } else {
                                self.last_edit_click =
                                    Some((Instant::now(), self.pointer_unitless));
                            }
                            if !handled_by_manip {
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
                                    for msg in mo.messages {
                                        self.send(msg);
                                    }
                                    handled_by_manip = true;
                                }
                            }
                        }

                        if !handled_by_manip {
                            let on_legend = self.editor.tool_mode == ToolMode::Navigate
                                && point_inside_legend(&self.graph, self.pointer_unitless);
                            if on_legend {
                                self.send(ClientMessage::PointerEvent {
                                    x: self.pointer_unitless[0],
                                    y: self.pointer_unitless[1],
                                    buttons: self.buttons_mask,
                                    modifiers: self.mods_mask,
                                    kind: PointerEventKind::Down,
                                    scroll: [0.0, 0.0],
                                    fingers: None,
                                });
                            } else {
                                let upd = self.camera_ctrl.on_pointer_down(
                                    &mut self.graph,
                                    self.pointer_unitless,
                                    btn,
                                    self.mods_mask,
                                );
                                let cam_consumed = self.camera_ctrl.gesture_3d.is_some()
                                    || !matches!(upd, InteractionUpdate::None);
                                self.handle_interaction_update(upd);
                                if btn == 0 {
                                    self.left_down_pos = Some(self.pointer_unitless);
                                }
                                if !cam_consumed {
                                    self.send(ClientMessage::PointerEvent {
                                        x: self.pointer_unitless[0],
                                        y: self.pointer_unitless[1],
                                        buttons: self.buttons_mask,
                                        modifiers: self.mods_mask,
                                        kind: PointerEventKind::Down,
                                        scroll: [0.0, 0.0],
                                        fingers: None,
                                    });
                                }
                            }
                        }
                    } else {
                        self.buttons_mask &= !bit;
                        let mut click_pos = if btn == 0 {
                            self.left_down_pos.take()
                        } else {
                            None
                        };
                        let clicked = self
                            .manip
                            .clicked_block(self.pointer_unitless)
                            .filter(|_| btn == 0);
                        // A click on a plot or an inset that a drag could move selects a point.
                        let clicked_plot = matches!(
                            clicked,
                            Some(LayoutBlockKind::Axis | LayoutBlockKind::Axis3 | LayoutBlockKind::Inset)
                        );
                        if clicked_plot {
                            self.manip.cancel_drag();
                            click_pos = Some(self.pointer_unitless);
                        }
                        if btn == 0 && self.manip.active_drag.is_some() {
                            if clicked == Some(LayoutBlockKind::Legend) {
                                self.manip.cancel_drag();
                                self.send(ClientMessage::PointerEvent {
                                    x: self.pointer_unitless[0],
                                    y: self.pointer_unitless[1],
                                    buttons: self.buttons_mask | bit,
                                    modifiers: self.mods_mask,
                                    kind: PointerEventKind::Down,
                                    scroll: [0.0, 0.0],
                                    fingers: None,
                                });
                                self.send(ClientMessage::PointerEvent {
                                    x: self.pointer_unitless[0],
                                    y: self.pointer_unitless[1],
                                    buttons: self.buttons_mask,
                                    modifiers: self.mods_mask,
                                    kind: PointerEventKind::Up,
                                    scroll: [0.0, 0.0],
                                    fingers: None,
                                });
                            } else {
                                let mo = self.manip.on_pointer_up(
                                    &self.graph,
                                    self.editor.doc.as_ref(),
                                    self.pointer_unitless,
                                );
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
                                    self.send(msg);
                                }
                                if created
                                    && matches!(
                                        self.editor.tool_mode,
                                        ToolMode::AddText
                                            | ToolMode::AddArrow
                                            | ToolMode::AddCallout
                                            | ToolMode::AddVSpan
                                            | ToolMode::AddHSpan
                                            | ToolMode::AddRect
                                            | ToolMode::AddHLine
                                            | ToolMode::AddVLine
                                            | ToolMode::AddInset
                                    )
                                {
                                    self.editor.pending_edit_newest_text = matches!(
                                        self.editor.tool_mode,
                                        ToolMode::AddText | ToolMode::AddCallout
                                    );
                                    self.editor.tool_mode = ToolMode::Navigate;
                                }
                            }
                        } else {
                            // Makie gets every release that the 3D camera does not take, so that
                            // a zoom or a pan that it started in Julia ends.
                            let had_gesture = self.camera_ctrl.gesture_3d.is_some();
                            let upd = self
                                .camera_ctrl
                                .on_pointer_up(&mut self.graph, self.pointer_unitless);
                            self.handle_interaction_update(upd);
                            if let Some(p0) = click_pos {
                                let is_click = (p0[0] - self.pointer_unitless[0])
                                    .hypot(p0[1] - self.pointer_unitless[1])
                                    < 4.0;
                                if is_click {
                                    if let Some(ws) = &mut self.win {
                                        let submitting = ws.submitting.clone();
                                        let _submitting =
                                            submitting.lock().unwrap_or_else(|e| e.into_inner());
                                        if let Ok(hits) = ws.renderer.pick_region(
                                            &ws.device,
                                            &ws.queue,
                                            &mut self.graph,
                                            ws.surface_config.width,
                                            ws.surface_config.height,
                                            self.pointer_unitless[0].round() as i32,
                                            self.pointer_unitless[1].round() as i32,
                                            5,
                                        ) {
                                            let (sel, pos) = match hits.first().copied() {
                                                Some((p, raw_i)) => {
                                                    if let Some((ri, rpos, _)) = resolve_picked_sample(
                                                        &self.graph,
                                                        p,
                                                        raw_i,
                                                        self.pointer_unitless,
                                                    ) {
                                                        (Some((p, ri)), Some(rpos))
                                                    } else {
                                                        let fallback_pos =
                                                            element_data_pos(&self.graph, p, raw_i);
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
                                            self.send(ClientMessage::SelectionChanged {
                                                plot_id: pid,
                                                element_index: idx,
                                            });
                                            if let (Some((p, i)), Some(ppos)) =
                                                (self.editor.selected_elem, self.editor.selected_pos)
                                            {
                                                if self.editor.has_custom_inspector_callback() {
                                                    self.send(ClientMessage::EditorCommand {
                                                        command:
                                                            EditorCommand::RequestCustomTooltip {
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
                            if !had_gesture {
                                self.send(ClientMessage::PointerEvent {
                                    x: self.pointer_unitless[0],
                                    y: self.pointer_unitless[1],
                                    buttons: self.buttons_mask,
                                    modifiers: self.mods_mask,
                                    kind: PointerEventKind::Up,
                                    scroll: [0.0, 0.0],
                                    fingers: None,
                                });
                            }
                        }
                    }
                    request_redraw = true;
                }
            }
            WindowEvent::MouseWheel { delta, phase, .. } if !consumed => {
                let (sx, mut sy, fingers) = match delta {
                    MouseScrollDelta::LineDelta(dx, dy) => (dx as f64, dy as f64, None),
                    MouseScrollDelta::PixelDelta(p) => {
                        let phase = match phase {
                            TouchPhase::Started => FingerPhase::Started,
                            TouchPhase::Moved => FingerPhase::Moved,
                            TouchPhase::Ended | TouchPhase::Cancelled => FingerPhase::Ended,
                        };
                        let fingers = Fingers { points: p.y / scale as f64, phase: Some(phase) };
                        (p.x / PIXELS_PER_STEP, p.y / PIXELS_PER_STEP, Some(fingers))
                    }
                };
                sy = sy.clamp(-5.0, 5.0);
                let upd = self.camera_ctrl.on_scroll(&mut self.graph, self.pointer_unitless, [0.0, sy]);
                let cam_consumed = !matches!(upd, InteractionUpdate::None);
                self.handle_interaction_update(upd);
                if !cam_consumed && self.editor.tool_mode == ToolMode::Navigate {
                    self.send(ClientMessage::PointerEvent {
                        x: self.pointer_unitless[0],
                        y: self.pointer_unitless[1],
                        buttons: self.buttons_mask,
                        modifiers: self.mods_mask,
                        kind: PointerEventKind::Scroll,
                        scroll: [sx.clamp(-5.0, 5.0), sy],
                        fingers,
                    });
                }
                // Makie answers a scroll that the viewer passes on. A frame drawn before the answer would
                // show nothing new, and the answer would wait until the screen has taken that frame.
                request_redraw = cam_consumed;
            }
            // A pinch on a touchpad zooms, as a scroll with Ctrl held, by the share that the
            // fingers moved apart.
            WindowEvent::PinchGesture { delta, .. } if !consumed => {
                let steps = (1.0 + delta).max(1e-3).ln() / -(1.0 - ZOOM_PER_STEP).ln();
                let upd = self.camera_ctrl.on_scroll(&mut self.graph, self.pointer_unitless, [0.0, steps]);
                let cam_consumed = !matches!(upd, InteractionUpdate::None);
                self.handle_interaction_update(upd);
                if !cam_consumed && self.editor.tool_mode == ToolMode::Navigate {
                    self.send(ClientMessage::PointerEvent {
                        x: self.pointer_unitless[0],
                        y: self.pointer_unitless[1],
                        buttons: self.buttons_mask,
                        modifiers: self.mods_mask | 0b0010,
                        kind: PointerEventKind::Scroll,
                        scroll: [0.0, steps],
                        fingers: None,
                    });
                }
                request_redraw = true;
            }
            WindowEvent::RedrawRequested => {
                self.redraw = true;
            }
            _ => {}
        }

        if request_redraw {
            self.redraw = true;
        }
    }

    // Ask Julia to lay out the figure in its new size, before the viewer draws it, so that the first
    // frame of this size can already show the new layout. Julia gets one size at a time:
    //
    //     window   │ size 1        │ size 2     │ size 3
    //     Julia    │ lay out 1 │   │ lay out 2 │ lay out 3 │
    //     frames               │ 1             │           │ 3
    fn ask_layout(&mut self) {
        let size = plot_size(self.plot_rect_pts);
        if size == self.last_sent_plot_size {
            return;
        }
        let now = Instant::now();
        self.layout_due.get_or_insert(now + LAYOUT_WAIT);
        let answered = !self.resize_in_flight || self.last_resize_send.elapsed() >= Duration::from_millis(180);
        if !answered {
            self.pending_resize_deadline = Some(self.last_resize_send + Duration::from_millis(180));
            return;
        }
        self.last_sent_plot_size = size;
        self.last_resize_send = now;
        self.resize_in_flight = true;
        self.pending_resize_deadline = None;
        self.graph.size = size;
        self.send(ClientMessage::ResizeEvent {
            width: size[0],
            height: size[1],
            px_per_unit: self.graph.px_per_unit,
        });
    }

    // The time at which the figure wants to draw next, if any.
    fn deadline(&self) -> Option<Instant> {
        self.pending_resize_deadline
    }

    // Draw a frame once the time of the deadline has come.
    fn check_deadline(&mut self) {
        if self.pending_resize_deadline.is_some_and(|at| Instant::now() >= at) {
            self.pending_resize_deadline = None;
            self.redraw = true;
        }
    }
}

/// The GPU device that every window of the process draws with, and its pipelines for each color
/// format of a window. Making the device and compiling the pipelines takes most of the time of
/// opening a window: 166 of 200 ms with Mesa's software driver lavapipe.
pub struct Gpu {
    instance: wgpu::Instance,
    adapter: wgpu::Adapter,
    device: wgpu::Device,
    queue: wgpu::Queue,
    pipelines: Vec<wgpu_makie_render::RenderPipelines>,
    // Configuring a surface waits until the queue of the device is empty, and wgpu fails with
    // "Failed to wait for GPU to come idle" if another thread submits work meanwhile. Each drawing
    // thread holds this lock while it draws a frame, picks a plot, or configures its surface.
    submitting: Arc<Mutex<()>>,
}

impl Gpu {
    fn new(event_loop: &ActiveEventLoop) -> Option<Gpu> {
        let instance = wgpu::Instance::new(wgpu::InstanceDescriptor::new_with_display_handle(
            Box::new(event_loop.owned_display_handle()),
        ));
        let adapter = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions {
            power_preference: wgpu::PowerPreference::HighPerformance,
            compatible_surface: None,
            force_fallback_adapter: false,
            ..Default::default()
        }))
        .ok()?;
        let (device, queue) = pollster::block_on(adapter.request_device(&wgpu::DeviceDescriptor {
            label: Some("wgpu_makie_window_device"),
            // A scene that the user scrolls can be far higher than the window.
            required_limits: wgpu::Limits {
                max_texture_dimension_2d: adapter.limits().max_texture_dimension_2d,
                ..Default::default()
            },
            ..Default::default()
        }))
        .ok()?;
        Some(Gpu { instance, adapter, device, queue, pipelines: Vec::new(), submitting: Arc::default() })
    }

    // The pipelines that draw into textures of `format`, compiled at the first request.
    fn pipelines(&mut self, format: wgpu::TextureFormat) -> wgpu_makie_render::RenderPipelines {
        if let Some(found) = self.pipelines.iter().find(|p| p.color_format() == format) {
            return found.clone();
        }
        let new = wgpu_makie_render::RenderPipelines::new(&self.device, format);
        self.pipelines.push(new.clone());
        new
    }
}

// A window on the event loop: the window, the state of egui that turns its events into input for
// egui, and the inbox of the drawing thread of its figure.
struct Shown {
    window: Arc<Window>,
    egui_state: egui_winit::State,
    draw: Sender<DrawInput>,
}

/// The handler of the event loop: it owns the window of each figure, passes each event of a window
/// to the drawing thread of its figure, and does what the drawing threads ask of their windows.
pub struct Hub {
    shown: HashMap<u64, Shown>,
    gpu: Option<Gpu>,
    windows: HashMap<WindowId, u64>,
    // Whether the event loop has started before. On macOS it starts again for each few milliseconds.
    started: bool,
    /// How many events the hub has handled, which tells whether the user or Julia is active.
    pub handled: u64,
    /// How many times the user moved the pointer, scrolled, pressed or resized a window.
    pub acted: u64,
}

impl Default for Hub {
    fn default() -> Self {
        Self::new()
    }
}

impl Hub {
    pub fn new() -> Self {
        Hub { shown: HashMap::new(), gpu: None, windows: HashMap::new(), started: false, handled: 0, acted: 0 }
    }

    fn close(&mut self, id: u64) {
        if let Some(shown) = self.shown.remove(&id) {
            self.windows.remove(&shown.window.id());
        }
    }
}

impl ApplicationHandler<HubEvent> for Hub {
    // Make the GPU device and compile the pipelines for the usual color format of a window as the
    // event loop starts, so that the first window opens as fast as the next ones.
    fn resumed(&mut self, event_loop: &ActiveEventLoop) {
        if !std::mem::replace(&mut self.started, true) {
            self.gpu = Gpu::new(event_loop);
            if let Some(gpu) = &mut self.gpu {
                gpu.pipelines(wgpu::TextureFormat::Bgra8Unorm);
            }
        }
    }

    fn user_event(&mut self, event_loop: &ActiveEventLoop, event: HubEvent) {
        self.handled += 1;
        match event {
            HubEvent::Open { id, draw } => {
                let (window, egui_state, ws, adapter_info) = open_window(event_loop, &mut self.gpu);
                if draw.send(DrawInput::Attach(Box::new(ws), adapter_info)).is_ok() {
                    self.windows.insert(window.id(), id);
                    self.shown.insert(id, Shown { window, egui_state, draw });
                }
            }
            HubEvent::Command { id, command } => {
                let Some(shown) = self.shown.get_mut(&id) else {
                    return;
                };
                match command {
                    WindowCommand::Title(title) => shown.window.set_title(&title),
                    WindowCommand::Size(size) => {
                        let _ = shown.window.request_inner_size(size);
                    }
                    WindowCommand::Focus => shown.window.focus_window(),
                    WindowCommand::Show => shown.window.set_visible(true),
                    WindowCommand::Platform(output) => {
                        shown.egui_state.handle_platform_output(&shown.window, output)
                    }
                }
            }
            HubEvent::Closed { id } => self.close(id),
        }
    }

    fn window_event(&mut self, _event_loop: &ActiveEventLoop, window_id: WindowId, event: WindowEvent) {
        self.handled += 1;
        let Some(shown) = self.windows.get(&window_id).and_then(|id| self.shown.get_mut(id)) else {
            return;
        };
        // macOS keeps the last frame of a window, and asks for the same frame again after each new size.
        if cfg!(target_os = "macos") && event == WindowEvent::RedrawRequested {
            return;
        }
        self.acted += u64::from(matches!(
            event,
            WindowEvent::CursorMoved { .. }
                | WindowEvent::MouseInput { .. }
                | WindowEvent::MouseWheel { .. }
                | WindowEvent::PinchGesture { .. }
                | WindowEvent::KeyboardInput { .. }
                | WindowEvent::Resized(_)
        ));
        let response = shown.egui_state.on_window_event(&shown.window, &event);
        let waits = cfg!(target_os = "macos")
            && matches!(event, WindowEvent::Resized(_))
            && shown.window.is_visible() == Some(true);
        let (shows, frame) = waits.then(|| std::sync::mpsc::sync_channel(0)).unzip();
        let input = WindowInput {
            input: shown.egui_state.take_egui_input(&shown.window),
            consumed: response.consumed,
            repaint: response.repaint,
            scale: shown.window.scale_factor() as f32,
            event,
            shows,
        };
        let sent = shown.draw.send(DrawInput::Window(input));
        // macOS shows the new size of the window once this function returns. The frame for that size is
        // shown here, so that both appear at the same moment:
        //
        //     window             │ size 1 ──────────── │ size 2 ────
        //     event loop         │ waits for frame 2 │ shows it
        //     drawing thread     │ lays out, draws 2 │
        if let (Ok(()), Some(frame)) = (sent, frame) {
            if let Ok(DrawnFrame { queue, texture, shown }) = frame.recv_timeout(FRAME_WAIT) {
                queue.present(texture);
                drop(shown);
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
        AxisMeta, AxisScale, CameraState, ColorSource, CoordSpace, LightState, LinesData,
        PlotPayload, PrimitiveKind, ScalarOrBuffer, SceneState, TypedBuffer,
    };
    use wgpu_makie_scene::camera::makie_ortho;

    #[test]
    fn headless_composited_ui_renders_crisp_text_and_plot() {
        let hr = HeadlessRenderer::new().expect("headless wgpu");
        let w = 1600u32;
        let h = 1000u32;
        let scale = 2.0f32;
        let mut renderer = WgpuRenderer::new(&hr.device, &hr.queue, wgpu::TextureFormat::Rgba8Unorm);
        let mut egui_renderer = egui_wgpu::Renderer::new(
            &hr.device,
            wgpu::TextureFormat::Rgba8Unorm,
            egui_wgpu::RendererOptions::default(),
        );
        let egui_ctx = egui::Context::default();

        let mut graph = SceneGraph::default();
        graph.apply(ServerMessage::Hello {
            protocol_version: 1,
            title: "Retina UI Check".into(),
            size: [800, 500],
            px_per_unit: 1.0,
        });
        assert!(!graph.editor_visible);
        graph.apply(ServerMessage::SetEditorVisible { visible: true });
        assert!(graph.editor_visible);
        graph.px_per_unit = scale;

        let mut model = EditorModel::new();
        let manip = DirectManipController::default();

        // First run UI pass to compute the exact central pane rect matching egui_winit HiDPI input
        let mut raw_input = egui::RawInput {
            screen_rect: Some(egui::Rect::from_min_size(
                egui::pos2(0.0, 0.0),
                egui::vec2(w as f32 / scale, h as f32 / scale),
            )),
            ..Default::default()
        };
        raw_input
            .viewports
            .entry(egui::ViewportId::ROOT)
            .and_modify(|vp| vp.native_pixels_per_point = Some(scale));
        let mut central = egui::Rect::NOTHING;
        let mut out1 = egui_ctx.run_ui(raw_input.clone(), |ui| {
            egui::Panel::top("tb").show(ui, |ui| {
                let _ = draw_toolbar(ui, &mut model, &graph, 120);
            });
            egui::Panel::right("ed").default_size(235.0).show(ui, |ui| {
                let _ = draw_editor_panel(ui, &mut model, &mut graph);
            });
            central = ui.available_rect_before_wrap();
            draw_canvas_overlays(ui.ctx(), &graph, &manip, &model, central);
            egui::Area::new(egui::Id::unique("ui_check_tooltip"))
                .fixed_pos(central.center() + egui::vec2(14.0, -14.0))
                .interactable(false)
                .order(egui::Order::Tooltip)
                .show(ui.ctx(), |ui| {
                    ui.style_mut().wrap_mode = Some(egui::TextWrapMode::Extend);
                    egui::Frame::popup(ui.style()).show(ui, |ui| {
                        ui.strong("sin(x)");
                        ui.monospace("x: 8.756");
                        ui.monospace("y: 0.6204");
                    });
                });
        });
        let cw = central.width().round().max(100.0);
        let ch = central.height().round().max(100.0);
        assert!(
            cw > 400.0 && cw < 600.0 && ch > 350.0 && ch < 490.0,
            "expected spacious central plot rect inside 800x500 logical, got {central:?}"
        );

        let proj = makie_ortho(0.0, 10.0, 0.0, 10.0, -1000.0, 1000.0);
        graph.apply(ServerMessage::UpsertScene {
            scene: SceneState {
                id: 1,
                parent: None,
                viewport: [0.0, 0.0, cw, ch],
                background: [1.0, 1.0, 1.0, 1.0],
                clear: true,
                visible: true,
                z: 0.0,
                scroll: [0.0; 2],
                camera: CameraState {
                    view: glam::Mat4::IDENTITY.to_cols_array(),
                    projection: proj,
                    projectionview: proj,
                    eyeposition: [0.0, 0.0, 5.0],
                    resolution: [cw, ch],
                    is_3d: false,
                    lookat: [0.0, 0.0, 0.0],
                    upvector: [0.0, 1.0, 0.0],
                    fov: 45.0,
                    near: -10.0,
                    far: 10.0,
                },
                lights: LightState {
                    ambient: [0.3; 3],
                    dir_color: [0.8; 3],
                    dir_direction: [1.0; 3],
                    camera_relative: false,
                    dir_lights: vec![],
                    point_lights: vec![],
                },
            },
        });
        graph.apply(ServerMessage::UpsertAxisMeta {
            axis: AxisMeta {
                axis_id: 1,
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
                title: "UI Check".into(),
                decorations: Default::default(),
            },
        });
        graph.apply(ServerMessage::UpsertPlot {
            plot: PlotPayload {
                id: 10,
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
                    positions: TypedBuffer::from_f32(&[0.5, 0.5, 0.0, 9.5, 9.5, 0.0]),
                    colors: ColorSource::Uniform {
                        rgba: [0.1, 0.35, 0.9, 1.0],
                    },
                    linewidth: ScalarOrBuffer::Scalar1(5.0),
                    linecap: 2,
                    joinstyle: 0,
                    miter_limit: 4.0,
                    pattern: None,
                    pattern_length: 1.0,
                    colormap: None,
                }),
                inspector: None,
            },
        });

        let win_h_pts = h as f32 / scale;
        let ox = (central.min.x * scale).round().max(0.0);
        let oy_bottom = ((win_h_pts - central.max.y) * scale).round().max(0.0);
        renderer.set_plot_offset_px([ox, oy_bottom]);
        renderer.prepare(&hr.device, &hr.queue, &mut graph, w, h);

        let mut out2 = egui_ctx.run_ui(raw_input.clone(), |ui| {
            egui::Panel::top("tb").show(ui, |ui| {
                let _ = draw_toolbar(ui, &mut model, &graph, 120);
            });
            egui::Panel::right("ed").default_size(235.0).show(ui, |ui| {
                let _ = draw_editor_panel(ui, &mut model, &mut graph);
            });
            central = ui.available_rect_before_wrap();
            draw_canvas_overlays(ui.ctx(), &graph, &manip, &model, central);
            egui::Area::new(egui::Id::unique("ui_check_tooltip"))
                .fixed_pos(central.center() + egui::vec2(14.0, -14.0))
                .interactable(false)
                .order(egui::Order::Tooltip)
                .show(ui.ctx(), |ui| {
                    ui.style_mut().wrap_mode = Some(egui::TextWrapMode::Extend);
                    egui::Frame::popup(ui.style()).show(ui, |ui| {
                        ui.strong("sin(x)");
                        ui.monospace("x: 8.756");
                        ui.monospace("y: 0.6204");
                    });
                });
        });

        let tex = hr.device.create_texture(&wgpu::TextureDescriptor {
            label: Some("ui_check_color"),
            size: wgpu::Extent3d {
                width: w,
                height: h,
                depth_or_array_layers: 1,
            },
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: wgpu::TextureFormat::Rgba8Unorm,
            usage: wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::COPY_SRC,
            view_formats: &[],
        });
        let view = tex.create_view(&Default::default());
        let screen_desc = egui_wgpu::ScreenDescriptor {
            size_in_pixels: [w, h],
            pixels_per_point: scale,
        };
        let tris = egui_ctx.tessellate(out2.shapes, out2.pixels_per_point);
        for (id, deltas) in out1.textures_delta.set.drain() {
            for d in &deltas {
                egui_renderer.update_texture(&hr.device, &hr.queue, id, d);
            }
        }
        for (id, deltas) in out2.textures_delta.set.drain() {
            for d in &deltas {
                egui_renderer.update_texture(&hr.device, &hr.queue, id, d);
            }
        }
        out1.textures_delta.clear();
        let mut encoder = hr.device.create_command_encoder(&Default::default());
        renderer.encode_render_pass(&mut encoder, &view, &graph, w, h, [1.0, 1.0, 1.0, 1.0]);
        let extra = egui_renderer.update_buffers(&hr.device, &hr.queue, &mut encoder, &tris, &screen_desc);
        {
            let rpass = encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
                label: Some("egui_check_pass"),
                color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                    view: &view,
                    depth_slice: None,
                    resolve_target: None,
                    ops: wgpu::Operations {
                        load: wgpu::LoadOp::Load,
                        store: wgpu::StoreOp::Store,
                    },
                })],
                depth_stencil_attachment: None,
                ..Default::default()
            });
            let mut rp = rpass.forget_lifetime();
            egui_renderer.render(&mut rp, &tris, &screen_desc);
        }
        let align = wgpu::COPY_BYTES_PER_ROW_ALIGNMENT;
        let unpadded = w * 4;
        let padded = unpadded.div_ceil(align) * align;
        let staging = hr.device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("ui_check_readback"),
            size: (padded * h) as u64,
            usage: wgpu::BufferUsages::MAP_READ | wgpu::BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });
        encoder.copy_texture_to_buffer(
            tex.as_image_copy(),
            wgpu::TexelCopyBufferInfo {
                buffer: &staging,
                layout: wgpu::TexelCopyBufferLayout {
                    offset: 0,
                    bytes_per_row: Some(padded),
                    rows_per_image: Some(h),
                },
            },
            wgpu::Extent3d {
                width: w,
                height: h,
                depth_or_array_layers: 1,
            },
        );
        let mut cmds = extra;
        cmds.push(encoder.finish());
        hr.queue.submit(cmds);

        let slice = staging.slice(..);
        let (tx, rx) = std::sync::mpsc::channel();
        slice.map_async(wgpu::MapMode::Read, move |r| {
            let _ = tx.send(r);
        });
        let _ = hr.device.poll(wgpu::PollType::wait_indefinitely());
        rx.recv().unwrap().unwrap();
        let mapped = slice.get_mapped_range().unwrap();
        let mut rgba = Vec::with_capacity((unpadded * h) as usize);
        for row in 0..h {
            let s = (row * padded) as usize;
            rgba.extend_from_slice(&mapped[s..s + unpadded as usize]);
        }
        drop(mapped);
        staging.unmap();
        out2.textures_delta.clear();

        // Save PNG for visual inspection first
        let mut f = std::fs::File::create("/tmp/wgpu_makie_ui_check.png").unwrap();
        let mut enc = png::Encoder::new(&mut f, w, h);
        enc.set_color(png::ColorType::Rgba);
        enc.set_depth(png::BitDepth::Eight);
        let mut writer = enc.write_header().unwrap();
        writer.write_image_data(&rgba).unwrap();

        let blue_total = rgba
            .chunks_exact(4)
            .filter(|px| px[2] > 180 && px[0] < 80)
            .count();
        let upper_right_blue = rgba
            .chunks_exact(4)
            .enumerate()
            .filter(|(idx, px)| {
                let x = (*idx as u32) % w;
                let y = (*idx as u32) / w;
                x > (central.min.x * scale + cw * scale * 0.65) as u32
                    && x < (central.max.x * scale) as u32
                    && y > (central.min.y * scale) as u32
                    && y < (central.min.y * scale + ch * scale * 0.45) as u32
                    && px[2] > 180
                    && px[0] < 80
            })
            .count();
        assert!(
            upper_right_blue > 40,
            "expected HiDPI central-pane line pixels in upper-right (central={central:?}, total_blue={blue_total}), got {upper_right_blue}"
        );
    }
}
