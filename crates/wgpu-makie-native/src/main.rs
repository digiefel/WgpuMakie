//! The program `wgpu-makie-viewer`: draws the figure that Julia sends through the socket
//! `--socket <path>`, in a window or, with `--headless`, offscreen.

use std::os::unix::net::UnixStream;
use std::sync::mpsc;
use std::sync::Mutex;
use wgpu_makie_native::{run_headless, Hub, HubEvent, Outbound};
use wgpu_makie_proto::{read_frame, write_frame, ServerMessage};
use winit::event_loop::EventLoop;

fn main() {
    let mut socket = None;
    let mut headless = false;
    let mut args = std::env::args().skip(1);
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--socket" => socket = args.next(),
            "--headless" => headless = true,
            _ => {}
        }
    }
    let socket = socket.expect("usage: wgpu-makie-viewer --socket <path> [--headless]");
    let mut read_stream = UnixStream::connect(&socket).expect("connect to WgpuMakie socket");
    let write_stream = Mutex::new(read_stream.try_clone().expect("clone socket stream"));
    let out: Outbound = Box::new(move |msg| {
        let _ = write_frame(&mut *write_stream.lock().unwrap(), &msg);
    });

    if headless {
        let (tx, rx) = mpsc::channel();
        std::thread::spawn(move || {
            while let Ok(Some(msg)) = read_frame::<_, ServerMessage>(&mut read_stream) {
                if tx.send(msg).is_err() {
                    break;
                }
            }
        });
        run_headless(rx, out);
        return;
    }

    let event_loop = EventLoop::<HubEvent>::with_user_event()
        .build()
        .expect("create event loop");
    let proxy = event_loop.create_proxy();
    let _ = proxy.send_event(HubEvent::Open { id: 0, out });
    std::thread::spawn(move || loop {
        match read_frame::<_, ServerMessage>(&mut read_stream) {
            Ok(Some(msg)) => {
                if proxy.send_event(HubEvent::Server { id: 0, msg }).is_err() {
                    break;
                }
            }
            Ok(None) | Err(_) => {
                let _ = proxy.send_event(HubEvent::Disconnected { id: 0 });
                break;
            }
        }
    });
    event_loop.run_app(&mut Hub::new(true)).expect("run winit event loop");
}
