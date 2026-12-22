//! The event loop on macOS, which Julia's main thread runs for a few milliseconds at a time.
//!
//! winit can do this too, with `pump_app_events`: each call starts the application by
//! `[NSApplication run]`, and stops it again as soon as no event waits. macOS takes about 8 ms for
//! that, so a window on a screen of 120 Hz would get events in every second frame only. Here,
//! `[NSApplication run]` itself returns once the time is over, and takes the events straight from
//! the queue of the application until then:
//!
//! ```text
//! frames of the screen   │       │       │       │
//! pump_app_events        ████████████████████████████   █ start and stop the application
//! run_for                e.......e.......e.......e...   e an event   . wait
//! ```

use objc2::runtime::{AnyClass, Imp, Sel};
use objc2::{sel, ClassType, MainThreadMarker};
use objc2_app_kit::{NSApplication, NSEventMask};
use objc2_foundation::{NSDate, NSDefaultRunLoopMode};
use std::cell::Cell;
use std::sync::OnceLock;
use std::time::{Duration, Instant};
use wgpu_makie_native::{Hub, HubEvent};
use winit::event_loop::EventLoop;
use winit::platform::pump_events::EventLoopExtPumpEvents;
use winit::platform::run_on_demand::EventLoopExtRunOnDemand;

type Run = unsafe extern "C-unwind" fn(&NSApplication, Sel);

// AppKit's own `[NSApplication run]`.
static APPKIT_RUN: OnceLock<Run> = OnceLock::new();

thread_local! {
    // How long `[NSApplication run]` waits for an event, during `run_for`.
    static WAIT: Cell<Option<Duration>> = const { Cell::new(None) };
}

// The least time to wait for an event. macOS lets winit handle the messages from other threads, and
// shows the changes of a window, only when the application waits.
const SHORTEST_WAIT: Duration = Duration::from_micros(200);

// Launch the application, which macOS needs before the first window.
fn launch(event_loop: &mut EventLoop<HubEvent>, hub: &mut Hub) {
    event_loop.pump_app_events(Some(Duration::ZERO), hub);
    APPKIT_RUN.get_or_init(|| {
        let class: &AnyClass = NSApplication::class();
        let method = class.instance_method(sel!(run)).expect("NSApplication has a method `run`");
        // SAFETY: `run` has the signature `Run`, and so does its replacement.
        unsafe {
            let replaced = method.set_implementation(std::mem::transmute::<Run, Imp>(run));
            std::mem::transmute::<Imp, Run>(replaced)
        }
    });
}

/// Handle the events that wait. If there are none, wait up to `wait` for the first one.
pub fn run_for(event_loop: &mut EventLoop<HubEvent>, hub: &mut Hub, wait: Duration) {
    if APPKIT_RUN.get().is_none() {
        return launch(event_loop, hub);
    }
    WAIT.set(Some(wait.max(SHORTEST_WAIT)));
    let _ = event_loop.run_app_on_demand(hub);
    WAIT.set(None);
}

// In place of `[NSApplication run]`.
unsafe extern "C-unwind" fn run(app: &NSApplication, selector: Sel) {
    let Some(wait) = WAIT.take() else {
        // SAFETY: These are the arguments of this call. Other code runs the application.
        return unsafe { APPKIT_RUN.get().expect("AppKit's `run`")(app, selector) };
    };
    debug_assert!(MainThreadMarker::new().is_some());
    let mut until = Instant::now() + wait;
    loop {
        let handled = objc2::rc::autoreleasepool(|_| {
            let left = until.saturating_duration_since(Instant::now());
            let date = NSDate::dateWithTimeIntervalSinceNow(left.as_secs_f64());
            // SAFETY: AppKit defines the mode.
            let mode = unsafe { NSDefaultRunLoopMode };
            let event = app.nextEventMatchingMask_untilDate_inMode_dequeue(NSEventMask::Any, Some(&date), mode, true);
            if let Some(event) = &event {
                app.sendEvent(event);
                app.updateWindows();
            }
            event.is_some()
        });
        if !handled {
            return;
        }
        // The first event ends the wait, once the events that arrived with it are handled too.
        until = until.min(Instant::now() + SHORTEST_WAIT);
    }
}
