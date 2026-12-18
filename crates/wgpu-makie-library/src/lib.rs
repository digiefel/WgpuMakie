//! The viewer of WgpuMakie as a library that Julia loads into its own process, in place of the
//! program `wgpu-makie-viewer`. Julia and the viewer exchange the same frames as through the
//! socket, by calling the C functions below.
//!
//! Julia never touches a window or the GPU. Each function only puts a message into a queue or
//! takes one out, and one thread, the thread of the event loop, draws and handles every window.
//! On Linux and Windows the event loop runs on a thread of its own. macOS allows windows only on
//! the main thread, so there Julia's main thread calls `wm_pump` every few milliseconds, which
//! handles the waiting events and returns.
//!
//! The viewer tells Julia that a reply waits by calling the function that Julia gave to `wm_open`,
//! libuv's `uv_async_send`, which is safe to call from any thread. Rust never runs Julia code.
//!
//! Every function returns 0 or a positive value when it succeeds, and a negative value when it
//! fails, also when the viewer panics, so that a bug in the viewer never ends Julia's process.

use std::collections::{HashMap, VecDeque};
use std::ffi::{c_int, c_void};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::mpsc::{self, Sender};
use std::sync::{Arc, Mutex, OnceLock};
use wgpu_makie_native::{run_headless, HubEvent, Outbound};
use wgpu_makie_proto::{read_frame, write_frame, ServerMessage};
use winit::event_loop::{EventLoop, EventLoopProxy};

/// A function that Julia gives to `wm_open`, with its argument: the viewer calls it after it puts
/// a frame into the queue of the figure.
pub type WakeFn = extern "C" fn(*mut c_void) -> c_int;

const FAILED: c_int = -1;
const NOT_STARTED: c_int = -2;
#[cfg_attr(not(target_os = "macos"), allow(dead_code))]
const NOT_MAIN_THREAD: c_int = -3;
const PANICKED: c_int = -4;

// The function and argument that wake Julia. libuv's async handle may be signaled from any thread.
struct Wake {
    call: WakeFn,
    arg: usize,
}

impl Wake {
    fn wake(&self) {
        (self.call)(self.arg as *mut c_void);
    }
}

// Where the messages of a figure go: to the event loop, for a figure in a window, or to the thread
// that draws a figure offscreen.
enum Route {
    Window,
    Offscreen(Sender<ServerMessage>),
}

// One figure that Julia opened: where its messages go, and the frames that wait for Julia.
struct Figure {
    route: Route,
    replies: Arc<Mutex<VecDeque<Vec<u8>>>>,
}

static PROXY: OnceLock<EventLoopProxy<HubEvent>> = OnceLock::new();
static FIGURES: OnceLock<Mutex<HashMap<u64, Figure>>> = OnceLock::new();
static NEXT_ID: AtomicU64 = AtomicU64::new(1);

fn figures() -> &'static Mutex<HashMap<u64, Figure>> {
    FIGURES.get_or_init(Default::default)
}

// Run `f`, and turn a panic into an error code.
fn guard(f: impl FnOnce() -> c_int) -> c_int {
    catch_unwind(AssertUnwindSafe(f)).unwrap_or(PANICKED)
}

#[cfg(target_os = "macos")]
thread_local! {
    // The event loop and its hub, which live on the main thread and run in `wm_pump`.
    static MAIN_LOOP: std::cell::RefCell<Option<(EventLoop<HubEvent>, wgpu_makie_native::Hub)>> =
        const { std::cell::RefCell::new(None) };
}

/// Start the event loop, once for the process. On macOS, call it from the main thread; Julia then
/// calls `wm_pump` there. Returns 0, or `NOT_MAIN_THREAD`.
#[no_mangle]
pub extern "C" fn wm_start() -> c_int {
    guard(|| {
        if PROXY.get().is_some() {
            return 0;
        }
        start()
    })
}

#[cfg(target_os = "macos")]
fn start() -> c_int {
    if objc2::MainThreadMarker::new().is_none() {
        return NOT_MAIN_THREAD;
    }
    let Ok(event_loop) = EventLoop::<HubEvent>::with_user_event().build() else {
        return FAILED;
    };
    let _ = PROXY.set(event_loop.create_proxy());
    MAIN_LOOP.with(|cell| *cell.borrow_mut() = Some((event_loop, wgpu_makie_native::Hub::new(false))));
    0
}

#[cfg(not(target_os = "macos"))]
fn start() -> c_int {
    let (tx, rx) = mpsc::channel();
    std::thread::Builder::new()
        .name("wgpu-makie-viewer".into())
        .spawn(move || {
            let mut builder = EventLoop::<HubEvent>::with_user_event();
            any_thread(&mut builder);
            let event_loop = match builder.build() {
                Ok(event_loop) => event_loop,
                Err(_) => return,
            };
            let _ = tx.send(event_loop.create_proxy());
            let _ = event_loop.run_app(&mut wgpu_makie_native::Hub::new(false));
        })
        .expect("start the thread of the viewer");
    match rx.recv() {
        Ok(proxy) => {
            let _ = PROXY.set(proxy);
            0
        }
        Err(_) => FAILED,
    }
}

// Let the event loop run on a thread other than the main one.
#[cfg(any(target_os = "linux", target_os = "freebsd"))]
fn any_thread(builder: &mut winit::event_loop::EventLoopBuilder<HubEvent>) {
    winit::platform::x11::EventLoopBuilderExtX11::with_any_thread(builder, true);
    winit::platform::wayland::EventLoopBuilderExtWayland::with_any_thread(builder, true);
}

#[cfg(target_os = "windows")]
fn any_thread(builder: &mut winit::event_loop::EventLoopBuilder<HubEvent>) {
    winit::platform::windows::EventLoopBuilderExtWindows::with_any_thread(builder, true);
}

/// Handle the events that wait, for at most `timeout_ms` milliseconds, and return. Only macOS
/// needs it, from the main thread; elsewhere it returns 0 at once.
#[no_mangle]
pub extern "C" fn wm_pump(timeout_ms: u32) -> c_int {
    guard(|| pump(timeout_ms))
}

#[cfg(target_os = "macos")]
fn pump(timeout_ms: u32) -> c_int {
    use winit::platform::pump_events::EventLoopExtPumpEvents;
    if objc2::MainThreadMarker::new().is_none() {
        return NOT_MAIN_THREAD;
    }
    MAIN_LOOP.with(|cell| match cell.borrow_mut().as_mut() {
        Some((event_loop, hub)) => {
            let timeout = std::time::Duration::from_millis(timeout_ms as u64);
            let _ = event_loop.pump_app_events(Some(timeout), hub);
            0
        }
        None => NOT_STARTED,
    })
}

#[cfg(not(target_os = "macos"))]
fn pump(_timeout_ms: u32) -> c_int {
    0
}

/// Open a figure, in a window or, with `offscreen` not 0, offscreen for images and SVG files.
/// `wake(arg)` tells Julia that a frame waits. Returns the id of the figure, or 0 on failure.
#[no_mangle]
pub extern "C" fn wm_open(offscreen: u8, wake: WakeFn, arg: *mut c_void) -> u64 {
    let wake = Wake { call: wake, arg: arg as usize };
    let mut id = 0;
    let code = guard(|| {
        let replies: Arc<Mutex<VecDeque<Vec<u8>>>> = Default::default();
        let queue = replies.clone();
        let out: Outbound = Box::new(move |msg| {
            let mut frame = Vec::new();
            if write_frame(&mut frame, &msg).is_ok() {
                queue.lock().unwrap().push_back(frame);
                wake.wake();
            }
        });
        let new_id = NEXT_ID.fetch_add(1, Ordering::Relaxed);
        let route = if offscreen != 0 {
            let (tx, rx) = mpsc::channel();
            std::thread::Builder::new()
                .name("wgpu-makie-offscreen".into())
                .spawn(move || run_headless(rx, out))
                .expect("start the thread of an offscreen figure");
            Route::Offscreen(tx)
        } else {
            let Some(proxy) = PROXY.get() else {
                return NOT_STARTED;
            };
            if proxy.send_event(HubEvent::Open { id: new_id, out }).is_err() {
                return FAILED;
            }
            Route::Window
        };
        figures().lock().unwrap().insert(new_id, Figure { route, replies });
        id = new_id;
        0
    });
    if code < 0 {
        0
    } else {
        id
    }
}

/// Give the figure `id` one frame, as Julia writes it to the socket: the length of the message in
/// 4 bytes, then the message.
#[no_mangle]
pub extern "C" fn wm_send(id: u64, bytes: *const u8, len: usize) -> c_int {
    guard(|| {
        if bytes.is_null() {
            return FAILED;
        }
        // SAFETY: Julia passes `len` bytes that stay valid during the call.
        let mut frame = unsafe { std::slice::from_raw_parts(bytes, len) };
        let Ok(Some(msg)) = read_frame::<_, ServerMessage>(&mut frame) else {
            return FAILED;
        };
        let figures = figures().lock().unwrap();
        let Some(figure) = figures.get(&id) else {
            return FAILED;
        };
        let sent = match &figure.route {
            Route::Window => PROXY.get().map(|p| p.send_event(HubEvent::Server { id, msg }).is_ok()),
            Route::Offscreen(tx) => Some(tx.send(msg).is_ok()),
        };
        if sent == Some(true) {
            0
        } else {
            FAILED
        }
    })
}

/// The length of the next frame that waits for Julia from the figure `id`, or -1 if none waits.
#[no_mangle]
pub extern "C" fn wm_next_length(id: u64) -> i64 {
    let mut length = -1;
    let code = guard(|| {
        if let Some(figure) = figures().lock().unwrap().get(&id) {
            if let Some(frame) = figure.replies.lock().unwrap().front() {
                length = frame.len() as i64;
            }
        }
        0
    });
    if code < 0 {
        code as i64
    } else {
        length
    }
}

/// Copy the next frame of the figure `id` into `buffer`, which holds `capacity` bytes, and remove
/// it from the queue. Returns the length of the frame, or a negative value if none waits or it
/// does not fit.
#[no_mangle]
pub extern "C" fn wm_take(id: u64, buffer: *mut u8, capacity: usize) -> i64 {
    let mut length = -1;
    let code = guard(|| {
        let figures = figures().lock().unwrap();
        let Some(figure) = figures.get(&id) else {
            return FAILED;
        };
        let mut replies = figure.replies.lock().unwrap();
        match replies.front() {
            Some(frame) if frame.len() <= capacity && !buffer.is_null() => {
                // SAFETY: Julia passes a buffer of `capacity` bytes that stays valid during the call.
                unsafe { std::ptr::copy_nonoverlapping(frame.as_ptr(), buffer, frame.len()) };
                length = frame.len() as i64;
                replies.pop_front();
                0
            }
            _ => FAILED,
        }
    });
    if code < 0 {
        code as i64
    } else {
        length
    }
}

/// Forget the figure `id` and close its window. Frames that still wait for Julia are dropped.
#[no_mangle]
pub extern "C" fn wm_close(id: u64) -> c_int {
    guard(|| {
        let Some(figure) = figures().lock().unwrap().remove(&id) else {
            return 0;
        };
        if let Route::Window = figure.route {
            if let Some(proxy) = PROXY.get() {
                let _ = proxy.send_event(HubEvent::Disconnected { id });
            }
        }
        0
    })
}
