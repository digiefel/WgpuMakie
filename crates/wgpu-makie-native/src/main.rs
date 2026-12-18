//! Standalone native WgpuMakie viewer (`--socket <path>` interactive or `--headless`).

use serde_bytes::ByteBuf;
use std::collections::HashMap;
use std::os::unix::net::UnixStream;
use std::sync::mpsc::{self, Receiver, Sender};
use std::sync::Arc;
use std::time::Instant;
use wgpu_makie_editor::{
    draw_canvas_overlays, draw_editor_panel, draw_inline_text_editor, draw_toolbar,
    show_timeline_bar, EditorAction, EditorModel, InlineTextEdit,
};
use wgpu_makie_proto::{
    read_frame, write_frame, ClientMessage, EditorCommand, LayoutBlockKind, PointerEventKind,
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
use winit::event::{ElementState, MouseButton, MouseScrollDelta, WindowEvent};
use winit::event_loop::{ActiveEventLoop, EventLoop, EventLoopProxy};
use winit::keyboard::{Key, NamedKey};
use winit::window::{Window, WindowId};

#[derive(Debug)]
enum AppEvent {
    Server(ServerMessage),
    Disconnected,
}

struct Args {
    socket: String,
    headless: bool,
}

fn parse_args() -> Args {
    let mut socket = None;
    let mut headless = false;
    let mut it = std::env::args().skip(1);
    while let Some(arg) = it.next() {
        match arg.as_str() {
            "--socket" => socket = it.next(),
            "--headless" => headless = true,
            _ => {}
        }
    }
    Args {
        socket: socket.expect("usage: wgpu-makie-viewer --socket <path> [--headless]"),
        headless,
    }
}

fn main() {
    let args = parse_args();
    if args.headless {
        run_headless(&args.socket);
    } else {
        run_windowed(&args.socket);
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

fn run_headless(socket_path: &str) {
    let mut stream = UnixStream::connect(socket_path).expect("connect to WgpuMakie socket");
    let mut hr = HeadlessRenderer::new().expect("initialize headless wgpu renderer");
    write_frame(
        &mut stream,
        &ClientMessage::Ready {
            backend_name: "wgpu-makie-headless".into(),
            adapter_info: "wgpu-headless".into(),
            px_per_unit: main_monitor_scale(),
        },
    )
    .expect("send Ready");

    let mut graph = SceneGraph::default();
    let mut svg_recording = wgpu_makie_svg::Recording::default();
    loop {
        match read_frame::<_, ServerMessage>(&mut stream) {
            Ok(Some(ServerMessage::Close)) | Ok(None) => break,
            Ok(Some(ServerMessage::RequestColorBuffer {
                request_id,
                width,
                height,
                px_per_unit,
            })) => {
                graph.px_per_unit = px_per_unit.max(0.5);
                let px_w = ((width as f32) * graph.px_per_unit).round().max(1.0) as u32;
                let px_h = ((height as f32) * graph.px_per_unit).round().max(1.0) as u32;
                let rgba = hr
                    .render_rgba8(&mut graph, px_w, px_h)
                    .expect("offscreen render");
                write_frame(
                    &mut stream,
                    &ClientMessage::ColorBufferReply {
                        request_id,
                        width: px_w,
                        height: px_h,
                        rgba: ByteBuf::from(rgba),
                    },
                )
                .expect("send ColorBufferReply");
            }
            Ok(Some(ServerMessage::AddSvgFrame { time })) => svg_recording.add(&graph, time),
            Ok(Some(ServerMessage::RequestSvg { request_id, duration, interpolate })) => {
                let svg = svg_recording.finish(&graph, duration, interpolate);
                write_frame(&mut stream, &ClientMessage::SvgReply { request_id, svg })
                    .expect("send SvgReply");
            }
            Ok(Some(ServerMessage::RequestPick {
                request_id,
                x,
                y,
                range,
                sorted,
            })) => {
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
                write_frame(
                    &mut stream,
                    &ClientMessage::PickReply { request_id, hits },
                )
                .expect("send PickReply");
            }
            Ok(Some(msg)) => {
                graph.apply(msg);
            }
            Err(e) => {
                eprintln!("wgpu-makie-viewer headless socket error: {e}");
                break;
            }
        }
    }
}

fn spawn_socket_threads(
    socket_path: &str,
    proxy: EventLoopProxy<AppEvent>,
) -> Sender<ClientMessage> {
    let mut read_stream = UnixStream::connect(socket_path).expect("connect to WgpuMakie socket");
    let mut write_stream = read_stream.try_clone().expect("clone socket stream");
    let (tx, rx): (Sender<ClientMessage>, Receiver<ClientMessage>) = mpsc::channel();

    std::thread::spawn(move || {
        while let Ok(msg) = rx.recv() {
            if write_frame(&mut write_stream, &msg).is_err() {
                break;
            }
        }
    });

    std::thread::spawn(move || loop {
        match read_frame::<_, ServerMessage>(&mut read_stream) {
            Ok(Some(msg)) => {
                let is_close = matches!(msg, ServerMessage::Close);
                let _ = proxy.send_event(AppEvent::Server(msg));
                if is_close {
                    break;
                }
            }
            Ok(None) | Err(_) => {
                let _ = proxy.send_event(AppEvent::Disconnected);
                break;
            }
        }
    });

    tx
}

struct WindowState {
    window: Arc<Window>,
    surface: wgpu::Surface<'static>,
    device: wgpu::Device,
    queue: wgpu::Queue,
    surface_config: wgpu::SurfaceConfiguration,
    renderer: WgpuRenderer,
    egui_ctx: egui::Context,
    egui_state: egui_winit::State,
    egui_renderer: egui_wgpu::Renderer,
    last_frame: Instant,
    fps_ema: f32,
}

struct ViewerApp {
    socket_path: String,
    proxy: Option<EventLoopProxy<AppEvent>>,
    tx: Option<Sender<ClientMessage>>,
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
}

impl ViewerApp {
    fn new(socket_path: String, proxy: EventLoopProxy<AppEvent>) -> Self {
        Self {
            socket_path,
            proxy: Some(proxy),
            tx: None,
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
        }
    }

    fn send(&self, msg: ClientMessage) {
        if let Some(tx) = &self.tx {
            let _ = tx.send(msg);
        }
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
            InteractionUpdate::AxisLimits(ref list) | InteractionUpdate::AxisReset(ref list) => {
                let reset = matches!(upd, InteractionUpdate::AxisReset(_));
                for &(axis_id, limits) in list {
                    self.interaction_seq += 1;
                    let seq = self.interaction_seq;
                    self.graph.local_axis_seq.insert(axis_id, seq);
                    self.send(ClientMessage::AxisLimitsChanged {
                        axis_id,
                        limits,
                        seq,
                        reset,
                    });
                }
            }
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
        let now = Instant::now();
        let dt = now.duration_since(ws.last_frame).as_secs_f32().max(1e-4);
        ws.last_frame = now;
        ws.fps_ema = if ws.fps_ema == 0.0 {
            1.0 / dt
        } else {
            ws.fps_ema * 0.9 + (1.0 / dt) * 0.1
        };

        if let Some(EditorAction::Send(msg)) = self.editor.step_playback(dt as f64) {
            if let Some(tx) = &self.tx {
                let _ = tx.send(msg);
            }
        }
        let mut needs_redraw = self.editor.is_timeline_playing();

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
        let scale = ws.window.scale_factor() as f32;
        self.graph.px_per_unit = scale;

        let raw_input = ws.egui_state.take_egui_input(&ws.window);
        let mut editor_actions: Vec<EditorAction> = Vec::new();
        let fps = ws.fps_ema;
        let frame_ms = dt * 1000.0;
        let mut central_rect = self.plot_rect_pts;
        let pixels_per_point = ws.egui_ctx.pixels_per_point().max(0.5);

        let full_output = ws.egui_ctx.run_ui(raw_input, |ui| {
            egui::Panel::top("wgpu_makie_top").show(ui, |ui| {
                editor_actions.extend(draw_toolbar(ui, &mut self.editor, &self.graph, fps, frame_ms));
            });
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

            // Box-zoom overlay & hover tooltip anchored to central plot pane
            let painter = ui.ctx().layer_painter(egui::LayerId::new(
                egui::Order::Foreground,
                egui::Id::unique("wgpu_makie_overlay"),
            ));
            let scale_to_pts = self.graph.px_per_unit / pixels_per_point;
            if let Some(r) = self.camera_ctrl.overlay_rect_px {
                let min_x = central_rect.min.x + r[0] * scale_to_pts;
                let max_x = central_rect.min.x + (r[0] + r[2]) * scale_to_pts;
                let max_y = central_rect.max.y - r[1] * scale_to_pts;
                let min_y = central_rect.max.y - (r[1] + r[3]) * scale_to_pts;
                let rect = egui::Rect::from_min_max(
                    egui::pos2(min_x, min_y),
                    egui::pos2(max_x, max_y),
                );
                painter.rect_filled(
                    rect,
                    0.0,
                    egui::Color32::from_rgba_unmultiplied(60, 140, 230, 50),
                );
                painter.rect_stroke(
                    rect,
                    0.0,
                    egui::Stroke::new(1.5, egui::Color32::from_rgb(60, 140, 230)),
                    egui::StrokeKind::Inside,
                );
            }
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
        ws.renderer.set_plot_offset_px([ox, oy_bottom]);
        ws.renderer
            .set_plot_clip_rect_px(Some([ox, oy_top, clip_w_px, clip_h_px]));

        let cw = central_rect.width().round().max(64.0) as u32;
        let ch = central_rect.height().round().max(64.0) as u32;
        let mut pending_resize = None;
        if self.window_shown && self.last_sent_plot_size != [cw, ch] {
            let elapsed_ms = self.last_resize_send.elapsed().as_millis();
            let ready = (!self.resize_in_flight && elapsed_ms >= 33) || elapsed_ms >= 180;
            if ready {
                self.last_sent_plot_size = [cw, ch];
                self.last_resize_send = Instant::now();
                self.resize_in_flight = true;
                self.pending_resize_deadline = None;
                self.graph.size = [cw, ch];
                pending_resize = Some(ClientMessage::ResizeEvent {
                    width: cw,
                    height: ch,
                    px_per_unit: scale,
                });
            } else {
                let wait_ms = if self.resize_in_flight { 180 } else { 35 };
                self.pending_resize_deadline =
                    Some(self.last_resize_send + std::time::Duration::from_millis(wait_ms));
            }
        } else {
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

        ws.egui_state
            .handle_platform_output(&ws.window, full_output.platform_output);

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
        ws.queue.present(frame);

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
                    self.last_resize_send = Instant::now() - std::time::Duration::from_millis(100);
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
        if let Some(msg) = pending_resize {
            self.send(msg);
        }
        if needs_redraw {
            if let Some(ws) = &self.win {
                ws.window.request_redraw();
            }
        }
    }
}

impl ApplicationHandler<AppEvent> for ViewerApp {
    fn resumed(&mut self, event_loop: &ActiveEventLoop) {
        if self.win.is_some() {
            return;
        }
        let proxy = self.proxy.take().expect("proxy");
        self.tx = Some(spawn_socket_threads(&self.socket_path, proxy));

        let attrs = Window::default_attributes()
            .with_title(&self.graph.title)
            .with_visible(false)
            .with_inner_size(LogicalSize::new(
                self.graph.size[0].max(320),
                self.graph.size[1].max(240),
            ));
        let window = Arc::new(event_loop.create_window(attrs).expect("create window"));

        let instance = wgpu::Instance::new(wgpu::InstanceDescriptor::new_with_display_handle(
            Box::new(window.clone()),
        ));
        let surface = instance
            .create_surface(window.clone())
            .expect("create surface");
        let adapter = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions {
            power_preference: wgpu::PowerPreference::HighPerformance,
            compatible_surface: Some(&surface),
            force_fallback_adapter: false,
            ..Default::default()
        }))
        .expect("request wgpu adapter");

        let info = adapter.get_info();
        let (device, queue) = pollster::block_on(adapter.request_device(&wgpu::DeviceDescriptor {
            label: Some("wgpu_makie_window_device"),
            ..Default::default()
        }))
        .expect("request wgpu device");

        let caps = surface.get_capabilities(&adapter);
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
        surface.configure(&device, &surface_config);

        let scale_factor = window.scale_factor() as f32;
        self.graph.px_per_unit = scale_factor;
        let renderer = WgpuRenderer::new(&device, &queue, color_format);
        let egui_ctx = egui::Context::default();
        let egui_state = egui_winit::State::new(
            egui_ctx.clone(),
            egui::ViewportId::ROOT,
            window.as_ref(),
            Some(scale_factor),
            None,
            None,
        );
        let egui_renderer = egui_wgpu::Renderer::new(
            &device,
            color_format,
            egui_wgpu::RendererOptions::default(),
        );

        self.win = Some(WindowState {
            window,
            surface,
            device,
            queue,
            surface_config,
            renderer,
            egui_ctx,
            egui_state,
            egui_renderer,
            last_frame: Instant::now(),
            fps_ema: 0.0,
        });

        self.send(ClientMessage::Ready {
            backend_name: "wgpu-makie-native".into(),
            adapter_info: format!("{} ({:?})", info.name, info.backend),
            px_per_unit: scale_factor,
        });
    }

    fn user_event(&mut self, event_loop: &ActiveEventLoop, event: AppEvent) {
        match event {
            AppEvent::Disconnected => {
                event_loop.exit();
            }
            AppEvent::Server(ServerMessage::Close) => {
                event_loop.exit();
            }
            AppEvent::Server(ServerMessage::RequestColorBuffer {
                request_id,
                width,
                height,
                px_per_unit,
            }) => {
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
            AppEvent::Server(ServerMessage::AddSvgFrame { time }) => {
                self.svg_recording.add(&self.graph, time);
            }
            AppEvent::Server(ServerMessage::RequestSvg { request_id, duration, interpolate }) => {
                let svg = self.svg_recording.finish(&self.graph, duration, interpolate);
                self.send(ClientMessage::SvgReply { request_id, svg });
            }
            AppEvent::Server(ServerMessage::RequestPick {
                request_id,
                x,
                y,
                range,
                sorted,
            }) => {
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
            AppEvent::Server(msg) => {
                if let ServerMessage::Hello { title, size, .. } = &msg {
                    self.forget_figure();
                    if let Some(ws) = &self.win {
                        // A new figure in a window that is open already comes to the front, as
                        // the window of a new viewer does.
                        if self.window_shown {
                            ws.window.focus_window();
                        }
                        ws.window.set_title(title);
                        let extra_h = 30;
                        let _ = ws.window.request_inner_size(LogicalSize::new(
                            size[0].max(320),
                            size[1].max(240) + extra_h,
                        ));
                    }
                    self.last_sent_plot_size = [size[0].max(64), size[1].max(64)];
                }
                if matches!(&msg, ServerMessage::SetEditorVisible { .. }) {
                    self.resize_in_flight = false;
                    self.pending_resize_deadline = None;
                    self.last_resize_send = Instant::now() - std::time::Duration::from_millis(100);
                }
                if matches!(
                    &msg,
                    ServerMessage::Batch { .. }
                        | ServerMessage::UpsertScene { .. }
                        | ServerMessage::UpsertLayoutMeta { .. }
                ) {
                    self.resize_in_flight = false;
                    if self.last_sent_plot_size != [
                        self.plot_rect_pts.width().round().max(64.0) as u32,
                        self.plot_rect_pts.height().round().max(64.0) as u32,
                    ] {
                        self.pending_resize_deadline = Some(Instant::now());
                    } else {
                        self.pending_resize_deadline = None;
                    }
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
                    self.graph.px_per_unit = ws.window.scale_factor() as f32;
                    if !self.window_shown && !self.graph.scenes.is_empty() {
                        self.window_shown = true;
                        ws.window.set_visible(true);
                    }
                    ws.window.request_redraw();
                }
            }
        }
    }

    fn window_event(
        &mut self,
        event_loop: &ActiveEventLoop,
        _window_id: WindowId,
        event: WindowEvent,
    ) {
        let mut request_redraw = false;
        let consumed = if let Some(ws) = &mut self.win {
            let resp = ws.egui_state.on_window_event(&ws.window, &event);
            if resp.repaint {
                request_redraw = true;
            }
            resp.consumed
        } else {
            false
        };

        match event {
            WindowEvent::CloseRequested => {
                self.send(ClientMessage::WindowClosed);
                event_loop.exit();
            }
            WindowEvent::Resized(new_size) => {
                if let Some(ws) = &mut self.win {
                    let w = new_size.width.max(1);
                    let h = new_size.height.max(1);
                    ws.surface_config.width = w;
                    ws.surface_config.height = h;
                    ws.surface.configure(&ws.device, &ws.surface_config);
                    let scale = ws.window.scale_factor() as f32;
                    self.graph.px_per_unit = scale;
                    ws.window.request_redraw();
                }
            }
            WindowEvent::ScaleFactorChanged { .. } => {
                if let Some(ws) = &self.win {
                    self.graph.px_per_unit = ws.window.scale_factor() as f32;
                    ws.window.request_redraw();
                }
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
                self.mods_mask = (self.mods_mask & !0b0111)
                    | (u8::from(s.shift_key()))
                    | (u8::from(s.control_key() || s.super_key()) << 1)
                    | (u8::from(s.alt_key()) << 2);
            }
            WindowEvent::KeyboardInput { event, .. } => {
                let pressed = event.state == ElementState::Pressed;
                if let Key::Character(c) = &event.logical_key {
                    let lower = c.to_lowercase();
                    if lower == "x" {
                        if pressed {
                            self.mods_mask |= 0b01000;
                        } else {
                            self.mods_mask &= !0b01000;
                        }
                    } else if lower == "y" {
                        if pressed {
                            self.mods_mask |= 0b10000;
                        } else {
                            self.mods_mask &= !0b10000;
                        }
                    }
                }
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
                        let dragging = self.camera_ctrl.gesture_2d.is_some()
                            || self.camera_ctrl.gesture_3d.is_some();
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
                                });
                            } else {
                                let upd = self.camera_ctrl.on_pointer_down(
                                    &mut self.graph,
                                    self.pointer_unitless,
                                    btn,
                                    self.mods_mask,
                                );
                                let cam_consumed = self.camera_ctrl.gesture_2d.is_some()
                                    || self.camera_ctrl.gesture_3d.is_some()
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
                                });
                                self.send(ClientMessage::PointerEvent {
                                    x: self.pointer_unitless[0],
                                    y: self.pointer_unitless[1],
                                    buttons: self.buttons_mask,
                                    modifiers: self.mods_mask,
                                    kind: PointerEventKind::Up,
                                    scroll: [0.0, 0.0],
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
                            let had_gesture = clicked_plot
                                || self.camera_ctrl.gesture_2d.is_some()
                                || self.camera_ctrl.gesture_3d.is_some();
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
                                });
                            }
                        }
                    }
                    request_redraw = true;
                }
            }
            WindowEvent::MouseWheel { delta, .. } if !consumed => {
                let (sx, mut sy) = match delta {
                    MouseScrollDelta::LineDelta(dx, dy) => (dx as f64, dy as f64),
                    MouseScrollDelta::PixelDelta(p) => (p.x / PIXELS_PER_STEP, p.y / PIXELS_PER_STEP),
                };
                sy = sy.clamp(-5.0, 5.0);
                // A positive x of winit moves the content right, which scrolls left.
                let upd = self.camera_ctrl.on_scroll(
                    &mut self.graph,
                    self.pointer_unitless,
                    [-sx.clamp(-5.0, 5.0), sy],
                    self.mods_mask,
                );
                let cam_consumed = !matches!(upd, InteractionUpdate::None);
                self.handle_interaction_update(upd);
                if !cam_consumed && self.editor.tool_mode == ToolMode::Navigate {
                    self.send(ClientMessage::PointerEvent {
                        x: self.pointer_unitless[0],
                        y: self.pointer_unitless[1],
                        buttons: self.buttons_mask,
                        modifiers: self.mods_mask,
                        kind: PointerEventKind::Scroll,
                        scroll: [sx, sy],
                    });
                }
                request_redraw = true;
            }
            // A pinch on a touchpad zooms, as a scroll with Ctrl held, by the share that the
            // fingers moved apart.
            WindowEvent::PinchGesture { delta, .. } if !consumed => {
                let steps = (1.0 + delta).max(1e-3).ln() / -(1.0 - ZOOM_PER_STEP).ln();
                let upd = self.camera_ctrl.on_scroll(
                    &mut self.graph,
                    self.pointer_unitless,
                    [0.0, steps],
                    self.mods_mask | 0b0010,
                );
                self.handle_interaction_update(upd);
                request_redraw = true;
            }
            WindowEvent::RedrawRequested => {
                self.render_frame();
            }
            _ => {}
        }

        if request_redraw {
            if let Some(ws) = &self.win {
                ws.window.request_redraw();
            }
        }
    }

    fn about_to_wait(&mut self, event_loop: &ActiveEventLoop) {
        if let Some(deadline) = self.pending_resize_deadline {
            if Instant::now() >= deadline {
                self.pending_resize_deadline = None;
                if let Some(ws) = &self.win {
                    ws.window.request_redraw();
                }
            } else {
                event_loop.set_control_flow(winit::event_loop::ControlFlow::WaitUntil(deadline));
                return;
            }
        }
        event_loop.set_control_flow(winit::event_loop::ControlFlow::Wait);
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

fn run_windowed(socket_path: &str) {
    let event_loop = EventLoop::<AppEvent>::with_user_event()
        .build()
        .expect("create event loop");
    let proxy = event_loop.create_proxy();
    let mut app = ViewerApp::new(socket_path.to_string(), proxy);
    event_loop.run_app(&mut app).expect("run winit event loop");
    let _ = HashMap::<u64, u64>::new();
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
                let _ = draw_toolbar(ui, &mut model, &graph, 120.0, 8.33);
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
                interactions: Default::default(),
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
                let _ = draw_toolbar(ui, &mut model, &graph, 120.0, 8.33);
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
