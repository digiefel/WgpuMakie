//! The WgpuMakie viewer compiled to WebAssembly, which draws with WebGPU into a canvas of a page.

use std::io::Cursor;
use wgpu_makie_proto::{read_frame, ProtoError, ServerMessage};

/// Decode one or more length-prefixed frames (or a single raw MessagePack frame) and count them.
pub fn decode_server_messages(bytes: &[u8]) -> Result<Vec<ServerMessage>, ProtoError> {
    if let Ok(single) = rmp_serde::from_slice::<ServerMessage>(bytes) {
        return Ok(vec![single]);
    }
    let mut cursor = Cursor::new(bytes);
    let mut out = Vec::new();
    while let Some(msg) = read_frame::<_, ServerMessage>(&mut cursor)? {
        out.push(msg);
    }
    Ok(out)
}

#[cfg(target_arch = "wasm32")]
mod wasm_host {
    use super::decode_server_messages;
    use wasm_bindgen::prelude::*;
    use wgpu_makie_embed::EmbeddedViewer;
    use std::cell::{Cell, RefCell};
    use std::rc::Rc;
    use wgpu_makie_render::RenderPipelines;

    #[wasm_bindgen]
    extern "C" {
        #[wasm_bindgen(js_namespace = console)]
        fn error(message: &str);
    }

    // A panic shows only as "unreachable" in the browser; print its message to the console first.
    fn report_panics() {
        static ONCE: std::sync::Once = std::sync::Once::new();
        ONCE.call_once(|| std::panic::set_hook(Box::new(|info| error(&info.to_string()))));
    }

    // The keys held, as the page gives them to each method that takes `modifiers`: the bits 1 to
    // 4 go to the plot, as the native viewer gives them, and the bits 32 and 64 tell egui which of
    // Cmd and Ctrl is held.
    const SHIFT: u8 = 1;
    const COMMAND: u8 = 2;
    const ALT: u8 = 4;
    const PLOT_KEYS: u8 = 7;
    const META: u8 = 32;
    const CTRL: u8 = 64;

    fn egui_modifiers(modifiers: u8) -> egui::Modifiers {
        egui::Modifiers {
            alt: modifiers & ALT != 0,
            ctrl: modifiers & CTRL != 0,
            shift: modifiers & SHIFT != 0,
            mac_cmd: modifiers & META != 0,
            command: modifiers & COMMAND != 0,
        }
    }

    /// The viewer of one canvas, exported via `wasm-bindgen`. It draws the plot, and around it, with
    /// egui, the toolbar and the editor panel of WgpuMakie.
    ///
    /// The page gives it the mouse and the keyboard of the canvas, in logical pixels from the top
    /// left corner of the canvas. egui takes what falls on its panels, and the plot the rest.
    // The WebGPU device of the page, which every viewer of the page draws with, and the pipelines
    // of WgpuMakie for each color format of a canvas. WebKit keeps part of the memory of each
    // device, shader module and pipeline until the page closes, even after the device is destroyed
    // and the garbage collector has collected them: about 0.3 MB for a viewer with its own. A plot
    // window of DataBrowserLive makes a new figure for each selection, so the page makes these once.
    struct PageGpu {
        instance: wgpu::Instance,
        adapter: wgpu::Adapter,
        device: wgpu::Device,
        queue: wgpu::Queue,
        pipelines: RefCell<Vec<RenderPipelines>>,
        // The number of pipelines, also those of egui, that the page has waited for.
        compiled: Cell<usize>,
        // The number of viewers made so far, each with a pipeline for egui.
        viewers: Cell<usize>,
    }

    thread_local! {
        static PAGE_GPU: RefCell<Option<Rc<PageGpu>>> = const { RefCell::new(None) };
    }

    impl PageGpu {
        async fn new() -> Result<PageGpu, JsValue> {
            let mut desc = wgpu::InstanceDescriptor::new_without_display_handle_from_env();
            desc.backends = wgpu::Backends::BROWSER_WEBGPU;
            let instance = wgpu::Instance::new(desc);
            // The adapter serves every canvas of the page, so it is not chosen for one of them.
            let adapter = instance
                .request_adapter(&wgpu::RequestAdapterOptions {
                    power_preference: wgpu::PowerPreference::HighPerformance,
                    compatible_surface: None,
                    force_fallback_adapter: false,
                    ..Default::default()
                })
                .await
                .map_err(|e| JsValue::from_str(&format!("no WebGPU adapter found: {e}")))?;
            let (device, queue) = adapter
                .request_device(&wgpu::DeviceDescriptor {
                    label: Some("wgpu_makie_web_device"),
                    // The limits of the graphics card, so that a plot can use its largest buffers.
                    required_limits: adapter.limits(),
                    ..Default::default()
                })
                .await
                .map_err(|e| JsValue::from_str(&format!("request_device failed: {e}")))?;
            // After a reset of the graphics card, the next viewer makes a new device.
            device.set_device_lost_callback(|_, _| {
                PAGE_GPU.with(|gpu| gpu.borrow_mut().take());
            });
            Ok(PageGpu {
                instance,
                adapter,
                device,
                queue,
                pipelines: RefCell::default(),
                compiled: Cell::new(0),
                viewers: Cell::new(0),
            })
        }

        // The pipelines that draw into textures of `format`, made at the first request.
        fn pipelines(&self, format: wgpu::TextureFormat) -> RenderPipelines {
            let mut made = self.pipelines.borrow_mut();
            if let Some(found) = made.iter().find(|p| p.color_format() == format) {
                return found.clone();
            }
            let new = RenderPipelines::new(&self.device, format);
            made.push(new.clone());
            new
        }
    }

    #[wasm_bindgen]
    pub struct WebViewer {
        // The device and the pipelines that the viewer draws with.
        gpu: Rc<PageGpu>,
        surface: wgpu::Surface<'static>,
        device: wgpu::Device,
        queue: wgpu::Queue,
        config: wgpu::SurfaceConfiguration,
        viewer: EmbeddedViewer,
        egui: egui::Context,
        egui_renderer: egui_wgpu::Renderer,
        // The input for the next frame of egui.
        events: Vec<egui::Event>,
        modifiers: u8,
        // The size of the canvas in logical pixels, and the physical pixels in each of them.
        logical: [f32; 2],
        pixels_per_point: f32,
        // The rectangle of the plot in the last frame, in logical pixels from the top left corner.
        plot: egui::Rect,
        // Whether a press of a button began on the plot: until its release, the plot gets the mouse.
        plot_drag: bool,
        copied: Option<String>,
        cursor: egui::CursorIcon,
    }

    // A closed viewer frees the graphics memory of its figure at once; the device and the pipelines
    // stay for the other viewers of the page.
    impl Drop for WebViewer {
        fn drop(&mut self) {
            self.viewer.renderer.destroy();
        }
    }

    #[wasm_bindgen]
    impl WebViewer {
        /// Create a `WebViewer` that draws into an HTML `<canvas>` with WebGPU. The viewers of a page
        /// share one device and one set of pipelines: call `create` again only after the call
        /// before it has finished, so that the first one makes them.
        pub async fn create(canvas: web_sys::HtmlCanvasElement) -> Result<WebViewer, JsValue> {
            report_panics();
            let gpu = match PAGE_GPU.with(|gpu| gpu.borrow().clone()) {
                Some(gpu) => gpu,
                None => {
                    let gpu = Rc::new(PageGpu::new().await?);
                    PAGE_GPU.with(|page| *page.borrow_mut() = Some(gpu.clone()));
                    gpu
                }
            };
            let PageGpu { instance, adapter, device, queue, .. } = &*gpu;
            let (device, queue) = (device.clone(), queue.clone());
            let target = wgpu::SurfaceTarget::Canvas(canvas.clone());
            let surface = instance
                .create_surface(target)
                .map_err(|e| JsValue::from_str(&format!("create_surface failed: {e}")))?;

            let caps = surface.get_capabilities(&adapter);
            let color_format = caps
                .formats
                .iter()
                .copied()
                .find(|f| !f.is_srgb())
                .unwrap_or(caps.formats[0]);
            let width = canvas.width().max(1);
            let height = canvas.height().max(1);
            let config = wgpu::SurfaceConfiguration {
                usage: wgpu::TextureUsages::RENDER_ATTACHMENT,
                format: color_format,
                color_space: wgpu::SurfaceColorSpace::Auto,
                width,
                height,
                present_mode: wgpu::PresentMode::AutoVsync,
                desired_maximum_frame_latency: 2,
                alpha_mode: caps.alpha_modes[0],
                view_formats: vec![],
            };
            surface.configure(&device, &config);

            let viewer = EmbeddedViewer::with_pipelines(&device, &queue, gpu.pipelines(color_format));
            let egui_renderer =
                egui_wgpu::Renderer::new(&device, color_format, egui_wgpu::RendererOptions::default());
            gpu.viewers.update(|n| n + 1);
            let logical = [width as f32, height as f32];
            Ok(Self {
                gpu: gpu.clone(),
                surface,
                device,
                queue,
                config,
                viewer,
                egui: egui::Context::default(),
                egui_renderer,
                events: Vec::new(),
                modifiers: 0,
                logical,
                pixels_per_point: 1.0,
                plot: egui::Rect::from_min_size(egui::Pos2::ZERO, egui::vec2(logical[0], logical[1])),
                plot_drag: false,
                copied: None,
                cursor: egui::CursorIcon::Default,
            })
        }

        /// Apply MessagePack server bytes (single raw message or length-prefixed batch).
        pub fn apply_message_bytes(&mut self, bytes: &[u8]) -> Result<(), JsValue> {
            let msgs = decode_server_messages(bytes)
                .map_err(|e| JsValue::from_str(&format!("decode error: {e}")))?;
            for m in msgs {
                self.viewer.apply_server_message(m);
            }
            Ok(())
        }

        /// Start a new figure on the same canvas, with the same device, pipelines and panels:
        /// later messages draw it from the beginning. The textures and buffers of the old figure
        /// are freed at once. Returns `false`, and changes nothing, when the device of the page was
        /// lost, such as after a reset of the graphics card: the page then makes a new viewer.
        /// The editor panel stays open or closed, and keeps the choices of the user, as
        /// `EditorModel::for_next_figure` lists them.
        pub fn restart(&mut self) -> bool {
            let current = PAGE_GPU.with(|page| page.borrow().as_ref().is_some_and(|gpu| Rc::ptr_eq(gpu, &self.gpu)));
            if !current {
                return false;
            }
            let format = self.config.format;
            let new = EmbeddedViewer::with_pipelines(&self.device, &self.queue, self.gpu.pipelines(format));
            let mut old = std::mem::replace(&mut self.viewer, new);
            old.renderer.destroy();
            self.viewer.graph.px_per_unit = self.pixels_per_point;
            self.viewer.graph.editor_visible = old.graph.editor_visible;
            self.viewer.editor = old.editor.for_next_figure();
            true
        }

        /// Drain queued client interaction and editor messages as JS `Uint8Array` payloads.
        pub fn drain_outbound_bytes(&mut self) -> Result<js_sys::Array, JsValue> {
            let frames = self
                .viewer
                .drain_outbound_raw()
                .map_err(|e| JsValue::from_str(&format!("encode error: {e}")))?;
            let arr = js_sys::Array::new();
            for f in frames {
                let ua = js_sys::Uint8Array::from(f.as_slice());
                arr.push(&ua);
            }
            Ok(arr)
        }

        /// Resize the canvas swapchain and update logical DPI scaling. In WebKit, a new size of the
        /// swapchain waits for the graphics process, so the canvas best has its size at `create`.
        pub fn resize(&mut self, width: u32, height: u32, dpr: f32) {
            let ppu = dpr.max(0.5);
            let px_w = ((width as f32) * ppu).round().max(1.0) as u32;
            let px_h = ((height as f32) * ppu).round().max(1.0) as u32;
            if (px_w, px_h) != (self.config.width, self.config.height) {
                self.config.width = px_w;
                self.config.height = px_h;
                self.surface.configure(&self.device, &self.config);
            }
            self.logical = [width.max(1) as f32, height.max(1) as f32];
            self.pixels_per_point = ppu;
            self.viewer.graph.px_per_unit = ppu;
        }

        /// Start to compile the programs of the graphics card that the figure needs and that no viewer
        /// of the page has used. Gives a promise that resolves when they are ready, or `undefined`
        /// when there is nothing to wait for.
        ///
        /// WebKit compiles them in another process, one after the other. The first time, each can take
        /// seconds; after that, macOS has them in a cache. Until they are ready, that process
        /// answers no call, and the page stands still if it makes one that needs an answer, such as
        /// showing a frame. So the page calls this before each frame, and no viewer of the page
        /// draws until the promise resolves.
        pub fn compile(&self) -> Option<js_sys::Promise> {
            let picking = self.viewer.editor.show_inspector_dock;
            self.gpu.pipelines(self.config.format).make_for(&self.viewer.graph, picking);
            let made: usize = self.gpu.pipelines.borrow().iter().map(|p| p.count()).sum();
            let made = made + self.gpu.viewers.get();
            if self.gpu.compiled.replace(made) == made {
                return None;
            }
            Some(js_sys::Promise::new(&mut |resolve, _| {
                self.queue.on_submitted_work_done(move || {
                    let _ = resolve.call0(&JsValue::UNDEFINED);
                });
            }))
        }

        /// Lay out the panels with egui, then draw the plot and the panels on the canvas. Gives the
        /// milliseconds after which to draw another frame, such as for the blinking cursor of a text
        /// field or for the point under the mouse, which the graphics card is looking for, or
        /// `Infinity` when nothing changes until the next input.
        pub fn render_frame(&mut self) -> Result<f64, JsValue> {
            let frame = match self.surface.get_current_texture() {
                wgpu::CurrentSurfaceTexture::Success(tex)
                | wgpu::CurrentSurfaceTexture::Suboptimal(tex) => tex,
                wgpu::CurrentSurfaceTexture::Outdated | wgpu::CurrentSurfaceTexture::Lost => {
                    self.surface.configure(&self.device, &self.config);
                    return Ok(0.0);
                }
                _ => return Ok(f64::INFINITY),
            };

            let waiting_for_inspector = self.viewer.update_inspector(
                &self.device,
                &self.queue,
                self.config.width,
                self.config.height,
            );

            let mut input = egui::RawInput {
                screen_rect: Some(egui::Rect::from_min_size(
                    egui::Pos2::ZERO,
                    egui::vec2(self.logical[0], self.logical[1]),
                )),
                time: Some(js_sys::Date::now() / 1000.0),
                max_texture_side: Some(self.device.limits().max_texture_dimension_2d as usize),
                events: std::mem::take(&mut self.events),
                ..Default::default()
            };
            if let Some(root) = input.viewports.get_mut(&egui::ViewportId::ROOT) {
                root.native_pixels_per_point = Some(self.pixels_per_point);
            }
            let mut plot = self.plot;
            let mut copied = None;
            let viewer = &mut self.viewer;
            let output = self.egui.run_ui(input, |ui| (plot, copied) = viewer.show_ui(ui));
            self.plot = plot;
            if copied.is_some() {
                self.copied = copied;
            }
            for command in &output.platform_output.commands {
                if let egui::OutputCommand::CopyText(text) = command {
                    self.copied = Some(text.clone());
                }
            }
            self.cursor = output.platform_output.cursor_icon;

            // The plot in physical pixels: its offset from the bottom left corner, and its clip
            // rectangle from the top left corner.
            let ppp = self.pixels_per_point;
            let left = (plot.min.x * ppp).round().max(0.0);
            let top = (plot.min.y * ppp).round().max(0.0);
            let bottom = ((self.logical[1] - plot.max.y) * ppp).round().max(0.0);
            let rise = (self.viewer.graph.rise(plot.height()) * ppp).round();
            self.viewer.renderer.set_plot_offset_px([left, bottom + rise]);
            self.viewer.renderer.set_plot_clip_rect_px(Some([
                left,
                top,
                (plot.width() * ppp).round().max(0.0),
                (plot.height() * ppp).round().max(0.0),
            ]));

            let screen = egui_wgpu::ScreenDescriptor {
                size_in_pixels: [self.config.width, self.config.height],
                pixels_per_point: output.pixels_per_point,
            };
            let triangles = self.egui.tessellate(output.shapes, output.pixels_per_point);
            for (id, deltas) in &output.textures_delta.set {
                for delta in deltas {
                    self.egui_renderer.update_texture(&self.device, &self.queue, *id, delta);
                }
            }

            let view = frame
                .texture
                .create_view(&wgpu::TextureViewDescriptor::default());
            let mut encoder = self.device.create_command_encoder(&Default::default());
            self.viewer.prepare_and_encode(
                &self.device,
                &self.queue,
                &mut encoder,
                &view,
                self.config.width,
                self.config.height,
            );
            let mut buffers = self.egui_renderer.update_buffers(
                &self.device,
                &self.queue,
                &mut encoder,
                &triangles,
                &screen,
            );
            {
                let pass = encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
                    label: Some("egui"),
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
                self.egui_renderer
                    .render(&mut pass.forget_lifetime(), &triangles, &screen);
            }
            for id in &output.textures_delta.free {
                self.egui_renderer.free_texture(id);
            }
            buffers.push(encoder.finish());
            self.queue.submit(buffers);
            self.queue.present(frame);

            if waiting_for_inspector {
                return Ok(0.0);
            }
            let delay = output
                .viewport_output
                .get(&egui::ViewportId::ROOT)
                .map(|v| v.repaint_delay.as_secs_f64() * 1000.0)
                .unwrap_or(f64::INFINITY);
            // egui asks for no frame with the longest duration; a timer of the page counts at most
            // 2^31 - 1 milliseconds and fires at once for more.
            Ok(if delay < 60_000.0 { delay } else { f64::INFINITY })
        }

        /// The size of the plot in the last frame, in logical pixels: the canvas without the
        /// toolbar and the editor panel. The figure in Julia takes this size.
        pub fn plot_size(&self) -> Vec<f32> {
            vec![self.plot.width().round().max(1.0), self.plot.height().round().max(1.0)]
        }

        // Whether the mouse at `x`, `y` goes to the plot: it is in the plot and on no panel or
        // window of egui, or a press of a button began on the plot.
        fn on_plot(&self, x: f32, y: f32) -> bool {
            self.plot_drag
                || (self.plot.contains(egui::pos2(x, y))
                    && self.egui.layer_id_at(egui::pos2(x, y)).is_none_or(|layer| {
                        layer.order == egui::Order::Background
                    }))
        }

        fn to_plot(&mut self, x: f32, y: f32) {
            self.viewer.on_pointer_move(
                (x - self.plot.min.x) as f64,
                (self.plot.max.y - y) as f64,
            );
        }

        /// The mouse moved to `x`, `y`, in logical pixels from the top left corner of the canvas.
        pub fn on_pointer_move(&mut self, x: f32, y: f32) {
            self.events.push(egui::Event::PointerMoved(egui::pos2(x, y)));
            if self.on_plot(x, y) {
                self.to_plot(x, y);
            } else {
                self.viewer.on_pointer_leave();
            }
        }

        /// The mouse left the canvas.
        pub fn on_pointer_leave(&mut self) {
            self.events.push(egui::Event::PointerGone);
            self.viewer.on_pointer_leave();
        }

        /// A button went down at `x`, `y`: 0 is the left button, 1 the right and 2 the middle.
        pub fn on_pointer_down(&mut self, x: f32, y: f32, button: u8, modifiers: u8) {
            self.modifiers = modifiers;
            self.events.push(egui::Event::PointerButton {
                pos: egui::pos2(x, y),
                button: egui_button(button),
                pressed: true,
                modifiers: egui_modifiers(modifiers),
            });
            if self.on_plot(x, y) {
                self.to_plot(x, y);
                self.plot_drag = true;
                self.viewer.on_pointer_down(button, modifiers & PLOT_KEYS);
            }
        }

        /// A button went up at `x`, `y`.
        pub fn on_pointer_up(&mut self, x: f32, y: f32, button: u8) {
            self.events.push(egui::Event::PointerButton {
                pos: egui::pos2(x, y),
                button: egui_button(button),
                pressed: false,
                modifiers: egui_modifiers(self.modifiers),
            });
            if self.plot_drag {
                self.to_plot(x, y);
                self.viewer.on_pointer_up(button);
                self.plot_drag = false;
            }
        }

        /// A scroll at `x`, `y`: in steps for the plot, as `on_scroll` of the embedded viewer
        /// takes them, and in logical pixels for egui.
        pub fn on_wheel(&mut self, x: f32, y: f32, steps_x: f64, steps_y: f64, pixels_x: f32, pixels_y: f32, modifiers: u8) {
            self.modifiers = modifiers;
            if self.on_plot(x, y) {
                self.to_plot(x, y);
                self.viewer.on_scroll(steps_x, steps_y, modifiers & PLOT_KEYS);
            } else {
                self.events.push(egui::Event::MouseWheel {
                    unit: egui::MouseWheelUnit::Point,
                    delta: egui::vec2(pixels_x, pixels_y),
                    phase: egui::TouchPhase::Move,
                    source: egui::MouseWheelSource::Unknown,
                    modifiers: egui_modifiers(modifiers),
                });
            }
        }

        /// A key went down or up, by the name that the browser gives it, such as `ArrowLeft` or
        /// `a`. Gives whether egui takes the keyboard, so that the page leaves the key alone. A
        /// key that egui leaves goes to Makie.
        pub fn on_key(&mut self, name: &str, pressed: bool, repeat: bool, modifiers: u8) -> bool {
            self.modifiers = modifiers;
            let held = egui_modifiers(modifiers);
            if let Some(key) = egui::Key::from_name(name) {
                if pressed && held.command && !held.alt {
                    match key {
                        egui::Key::C => self.events.push(egui::Event::Copy),
                        egui::Key::X => self.events.push(egui::Event::Cut),
                        _ => {}
                    }
                }
                self.events.push(egui::Event::Key {
                    key,
                    physical_key: None,
                    pressed,
                    repeat,
                    modifiers: held,
                });
            }
            self.events.push(egui::Event::ModifiersChanged(held));
            let taken = self.egui.egui_wants_keyboard_input();
            if !taken && !name.is_empty() {
                self.viewer.on_key(name, pressed, modifiers & PLOT_KEYS);
            }
            taken
        }

        /// A key that went down or up elsewhere on the page, as `on_key` takes it. It goes to
        /// Makie alone, so that holding x limits a zoom to x even when the canvas does not have
        /// the keyboard.
        pub fn on_page_key(&mut self, name: &str, pressed: bool, modifiers: u8) {
            self.viewer.on_key(name, pressed, modifiers & PLOT_KEYS);
        }

        /// Text that the user typed or pasted.
        pub fn on_text(&mut self, text: String) {
            self.events.push(egui::Event::Text(text));
        }

        /// Text that the user pasted.
        pub fn on_paste(&mut self, text: String) {
            self.events.push(egui::Event::Paste(text));
        }

        /// Whether a text field of egui has the keyboard.
        pub fn wants_keyboard(&self) -> bool {
            self.egui.egui_wants_keyboard_input()
        }

        /// The text that the user copied since the last call, such as the code of the plot, for
        /// the page to put on the clipboard.
        pub fn take_copied_text(&mut self) -> Option<String> {
            self.copied.take()
        }

        /// The CSS cursor that egui asks for, such as `text` over a text field.
        pub fn cursor(&self) -> String {
            match self.cursor {
                egui::CursorIcon::Text => "text",
                egui::CursorIcon::PointingHand => "pointer",
                egui::CursorIcon::ResizeHorizontal | egui::CursorIcon::ResizeColumn => "col-resize",
                egui::CursorIcon::ResizeVertical | egui::CursorIcon::ResizeRow => "row-resize",
                egui::CursorIcon::Grab => "grab",
                egui::CursorIcon::Grabbing => "grabbing",
                egui::CursorIcon::Crosshair => "crosshair",
                egui::CursorIcon::Move | egui::CursorIcon::AllScroll => "move",
                egui::CursorIcon::NotAllowed | egui::CursorIcon::NoDrop => "not-allowed",
                _ => "default",
            }
            .into()
        }

        pub fn exported_code(&self) -> String {
            self.viewer.editor.exported_code.clone()
        }
    }

    // The buttons of egui, from 0 for the left button, 1 for the right and 2 for the middle.
    fn egui_button(button: u8) -> egui::PointerButton {
        match button {
            1 => egui::PointerButton::Secondary,
            2 => egui::PointerButton::Middle,
            _ => egui::PointerButton::Primary,
        }
    }
}

#[cfg(target_arch = "wasm32")]
pub use wasm_host::WebViewer;

#[cfg(test)]
mod tests {
    use super::*;
    use wgpu_makie_proto::write_frame;

    #[test]
    fn decodes_raw_and_framed_messages() {
        let m1 = ServerMessage::Hello {
            protocol_version: 1,
            title: "WASM".into(),
            size: [800, 600],
            px_per_unit: 2.0,
        };
        let raw = rmp_serde::to_vec_named(&m1).unwrap();
        assert_eq!(decode_server_messages(&raw).unwrap(), vec![m1.clone()]);

        let mut framed = Vec::new();
        write_frame(&mut framed, &m1).unwrap();
        write_frame(&mut framed, &ServerMessage::SetEditorVisible { visible: false }).unwrap();
        assert_eq!(decode_server_messages(&framed).unwrap().len(), 2);
    }
}
