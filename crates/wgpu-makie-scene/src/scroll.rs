//! Scrolling of a scene by the user. The viewer moves the scene itself, so that it follows the
//! fingers in the next frame, and tells Julia afterwards how far the user has scrolled.
//!
//! What happens depends on the device that scrolls:
//!
//! ```text
//! mouse wheel                          touchpad
//!      │ one step                           │ points
//!      ▼                                    ▼
//! ┌──────────┐                        ┌──────────┐ lifted past the end   ┌────────┐
//! │  Glide   │ comes to rest where    │ Fingers  │──────────────────────▶│ Spring │──▶ rests at
//! │          │ the steps add up to    │          │                       │        │    the end
//! └──────────┘                        └────┬─────┘                       └────────┘
//!                                          │ lifted while it moves            ▲
//!                                          ▼                                  │ reaches the end
//!                                     ┌──────────┐                            │
//!                                     │  Coast   │────────────────────────────┘
//!                                     └──────────┘ slows down until it rests
//! ```
//!
//! macOS sends the movement after the fingers lift as more points; elsewhere the viewer computes it.

use crate::scene::SceneGraph;

/// The time in seconds in which a scene covers 63 % of the way that a mouse wheel moves it.
const GLIDE_TIME: f64 = 0.05;
/// The time in seconds in which a scene that coasts loses 63 % of its speed.
const COAST_TIME: f64 = 0.325;
/// The stiffness of the spring, in 1/s. The scene is back after about 4 / SPRING seconds.
const SPRING: f64 = 14.0;
/// The time in seconds over which the speed of the fingers is measured.
const SPEED_TIME: f64 = 0.04;
/// The speed of the fingers, in points per second, above which the scene moves on without them.
const COAST_SPEED: f64 = 50.0;
/// macOS sends the movement after the fingers lift within this time. Fingers take longer to return.
const LIFT_TIME: f64 = 0.06;

#[derive(Debug, Clone, Copy, PartialEq)]
pub enum FingerPhase {
    Started,
    Moved,
    Ended,
}

#[derive(Debug, Clone, Copy, PartialEq)]
enum Motion {
    /// The place that the steps of the mouse wheel add up to.
    Glide { target: f64 },
    /// Where the scene would be if it had no end. Past the end, it follows the fingers less and less.
    Fingers { free: f64 },
    /// `system` tells that macOS sends the points; else the viewer slows the scene down.
    Coast { system: bool },
    /// The scene is past `end`, by `past` and with `speed` when the spring took it at `since`.
    Spring { end: f64, past: f64, speed: f64, since: f64 },
    /// The fingers have left a scene that is within its ends.
    Lifted,
}

#[derive(Debug, Clone, Copy)]
struct Active {
    scene: u64,
    version: u32,
    motion: Motion,
    /// Points per second; positive toward the end of the contents.
    speed: f64,
    /// The time of the last input or frame.
    at: f64,
}

/// The scroll of the scene that the user scrolls now, or scrolled last. The times are in seconds
/// from any moment, the same one in each call.
#[derive(Debug, Default)]
pub struct Scroller {
    active: Option<Active>,
    /// The scene that moved since the last `take_moved`.
    moved: Option<u64>,
}

/// How far a scene goes past its end when the fingers pull it by `pull` points, in a window of
/// `height` points: about half as far at first, and never by more than the height.
fn stretch(pull: f64, height: f64) -> f64 {
    pull.signum() * height * (1.0 - 1.0 / (pull.abs() * 0.55 / height + 1.0))
}

/// The `pull` for which `stretch` gives `past`.
fn unstretch(past: f64, height: f64) -> f64 {
    let share = (past.abs() / height).min(0.99);
    past.signum() * height / 0.55 * (1.0 / (1.0 - share) - 1.0)
}

impl Scroller {
    /// A mouse wheel turned by `lines` steps over `pos`; positive steps turn it away from the user.
    /// Returns whether a scene there scrolls.
    pub fn on_wheel(&mut self, graph: &mut SceneGraph, pos: [f64; 2], lines: f64, now: f64) -> bool {
        let Some(id) = graph.scroll_scene_at(pos) else {
            return false;
        };
        let Some((place, area)) = graph.scroll_place(id) else {
            return false;
        };
        let from = match self.current(graph, id) {
            Some(Active { motion: Motion::Glide { target }, .. }) => target,
            _ => place,
        };
        let target = (from - lines * area.step as f64).clamp(0.0, area.length as f64);
        let at = match self.active {
            Some(Active { motion: Motion::Glide { .. }, at, .. }) => at,
            _ => now,
        };
        self.active = Some(Active { scene: id, version: area.version, motion: Motion::Glide { target }, speed: 0.0, at });
        true
    }

    /// Two fingers on a touchpad moved the contents under `pos` down by `points`. Returns whether a
    /// scene there scrolls. `coasts` tells that the system sends points after the fingers lift.
    pub fn on_fingers(
        &mut self,
        graph: &mut SceneGraph,
        pos: [f64; 2],
        points: f64,
        phase: FingerPhase,
        coasts: bool,
        now: f64,
    ) -> bool {
        // A scene that the fingers move keeps them when the pointer leaves it.
        let held = self.active.filter(|a| phase != FingerPhase::Started && now - a.at < 0.5).map(|a| a.scene);
        let Some(id) = held.filter(|id| graph.scroll_place(*id).is_some()).or_else(|| graph.scroll_scene_at(pos)) else {
            return false;
        };
        let Some((place, area)) = graph.scroll_place(id) else {
            return false;
        };
        let (length, height) = (area.length as f64, graph.scroll_height(id));
        let end = place.clamp(0.0, length);
        let current = self.current(graph, id);
        let mut active = current.unwrap_or(Active { scene: id, version: area.version, motion: Motion::Lifted, speed: 0.0, at: now });

        let resumes = coasts && active.motion == Motion::Lifted && now - active.at < LIFT_TIME && active.speed.abs() > COAST_SPEED;
        let springs = matches!(active.motion, Motion::Spring { .. });
        match (phase, active.motion) {
            (FingerPhase::Started, _) if current.is_some() && resumes => active.motion = Motion::Coast { system: true },
            // The system goes on sending points after the scene has reached its end.
            (FingerPhase::Started, _) if springs && coasts && points != 0.0 && now - active.at < LIFT_TIME => return true,
            (FingerPhase::Started, _) | (FingerPhase::Moved, Motion::Glide { .. } | Motion::Lifted | Motion::Coast { system: false }) => {
                active.motion = Motion::Fingers { free: end + unstretch(place - end, height) };
                active.speed = 0.0;
                active.at = now;
            }
            (_, Motion::Spring { .. }) => return true,
            _ => {}
        }

        let dt = (now - active.at).max(0.0);
        active.speed = active.speed * (-dt / SPEED_TIME).exp() - points / SPEED_TIME;
        active.at = now;
        match active.motion {
            Motion::Fingers { free } => {
                let free = free - points;
                let end = free.clamp(0.0, length);
                let place = end + stretch(free - end, height);
                self.place(graph, id, place);
                active.motion = Motion::Fingers { free };
                if phase == FingerPhase::Ended {
                    active.motion = if place != end {
                        Motion::Spring { end, past: place - end, speed: 0.0, since: now }
                    } else if !coasts && active.speed.abs() > COAST_SPEED {
                        Motion::Coast { system: false }
                    } else {
                        Motion::Lifted
                    };
                }
            }
            Motion::Coast { .. } => {
                active.motion = self.coast(graph, id, place - points, length, active.speed, now, true);
                if phase == FingerPhase::Ended && matches!(active.motion, Motion::Coast { .. }) {
                    active.motion = Motion::Lifted;
                    active.speed = 0.0;
                }
            }
            _ => {}
        }
        self.active = Some(active);
        true
    }

    /// Scroll the scene under `pos` by `points` at once, for a browser, which smooths the scroll
    /// itself. Returns whether a scene there scrolls.
    pub fn on_points(&mut self, graph: &mut SceneGraph, pos: [f64; 2], points: f64) -> bool {
        let Some(id) = graph.scroll_scene_at(pos) else {
            return false;
        };
        let Some((place, area)) = graph.scroll_place(id) else {
            return false;
        };
        self.active = None;
        self.place(graph, id, (place - points).clamp(0.0, area.length as f64));
        true
    }

    /// Move the scene to where it is at the time `now`. Returns whether it still moves, so that the
    /// viewer draws one more frame.
    pub fn advance(&mut self, graph: &mut SceneGraph, now: f64) -> bool {
        let Some(id) = self.active.map(|a| a.scene) else {
            return false;
        };
        let (Some(mut active), Some((place, area))) = (self.current(graph, id), graph.scroll_place(id)) else {
            self.active = None;
            return false;
        };
        let length = area.length as f64;
        let dt = (now - active.at).max(0.0);
        match active.motion {
            Motion::Glide { target } => {
                let target = target.clamp(0.0, length);
                let next = target + (place - target) * (-dt / GLIDE_TIME).exp();
                let rests = (next - target).abs() < 0.5;
                self.place(graph, id, if rests { target } else { next });
                active.at = now;
                self.active = (!rests).then_some(active);
            }
            Motion::Coast { system: false } => {
                let slower = active.speed * (-dt / COAST_TIME).exp();
                let next = place + (active.speed - slower) * COAST_TIME;
                active.speed = slower;
                active.at = now;
                active.motion = self.coast(graph, id, next, length, slower, now, false);
                let rests = slower.abs() < 10.0 && matches!(active.motion, Motion::Coast { .. });
                self.active = (!rests).then_some(active);
            }
            Motion::Spring { end, past, speed, since } => {
                // A spring that comes back without swinging over the end.
                let t = now - since;
                let x = (past + (speed + SPRING * past) * t) * (-SPRING * t).exp();
                let rests = t > 0.1 && x.abs() < 0.5;
                self.place(graph, id, if rests { end.min(length) } else { end + x });
                // The time stays that of the last points, which tells their end.
                self.active = Some(if rests { Active { motion: Motion::Lifted, speed: 0.0, ..active } } else { active });
                return !rests;
            }
            Motion::Fingers { .. } | Motion::Coast { system: true } | Motion::Lifted => return false,
        }
        self.active.is_some()
    }

    /// The scene that moved since the last call, how far the user has scrolled it, and the version of
    /// its place.
    pub fn take_moved(&mut self, graph: &SceneGraph) -> Option<(u64, f32, u32)> {
        let id = self.moved.take()?;
        graph.scroll_place(id).map(|(place, area)| (id, place as f32, area.version))
    }

    // The motion of the scene `id`, unless Julia has given it another place since.
    fn current(&self, graph: &SceneGraph, id: u64) -> Option<Active> {
        let version = graph.scroll_place(id)?.1.version;
        self.active.filter(|a| a.scene == id && a.version == version)
    }

    fn place(&mut self, graph: &mut SceneGraph, id: u64, place: f64) {
        if graph.scroll_to(id, place) {
            self.moved = Some(id);
        }
    }

    // Move a scene that coasts to `next`. At its end, the spring catches it.
    #[allow(clippy::too_many_arguments)]
    fn coast(&mut self, graph: &mut SceneGraph, id: u64, next: f64, length: f64, speed: f64, now: f64, system: bool) -> Motion {
        let end = next.clamp(0.0, length);
        self.place(graph, id, end);
        if next == end {
            Motion::Coast { system }
        } else {
            Motion::Spring { end, past: 0.0, speed, since: now }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::scene::tests::dummy_scene;
    use wgpu_makie_proto::{SceneState, ScrollState, ServerMessage};

    const POINTER: [f64; 2] = [200.0, 150.0];

    // A window of 300 points on contents of 1000, which start 700 points below their own scene.
    fn graph() -> SceneGraph {
        let mut graph = SceneGraph { px_per_unit: 1.0, ..Default::default() };
        graph.apply(ServerMessage::UpsertScene { scene: dummy_scene(1, 0.2) });
        graph.apply(ServerMessage::UpsertScene { scene: contents(0.0, 700.0, 1) });
        graph
    }

    fn contents(scrolled: f32, length: f32, version: u32) -> SceneState {
        SceneState {
            parent: Some(1),
            viewport: [0.0, 0.0, 400.0, 1000.0],
            scroll: [0.0, -700.0 + scrolled],
            scroll_area: Some(ScrollState { scrolled, length, step: 30.0, version, held: false }),
            ..dummy_scene(2, 0.2)
        }
    }

    fn place(graph: &SceneGraph) -> f64 {
        graph.scroll_place(2).unwrap().0
    }

    // Draw frames at 100 Hz from `from` until the scene rests; returns the places on the way.
    fn run(scroller: &mut Scroller, graph: &mut SceneGraph, from: f64) -> Vec<f64> {
        let mut places = Vec::new();
        for i in 1..1000 {
            let more = scroller.advance(graph, from + i as f64 * 0.01);
            places.push(place(graph));
            if !more {
                return places;
            }
        }
        panic!("the scene never rests");
    }

    #[test]
    fn a_wheel_glides_to_the_sum_of_its_steps() {
        let (mut graph, mut scroller) = (graph(), Scroller::default());
        assert!(!scroller.on_wheel(&mut graph, [500.0, 150.0], -1.0, 0.0));
        assert!(scroller.on_wheel(&mut graph, POINTER, -1.0, 0.0));
        assert!(scroller.on_wheel(&mut graph, POINTER, -1.0, 0.0));
        let places = run(&mut scroller, &mut graph, 0.0);
        assert!(places[0] > 5.0 && places.is_sorted());
        assert_eq!(place(&graph), 60.0);
        assert_eq!(graph.scenes[&2].state.viewport[1], -640.0);
        assert_eq!(scroller.take_moved(&graph), Some((2, 60.0, 1)));
        // The contents end 700 points further down.
        scroller.on_wheel(&mut graph, POINTER, -100.0, 5.0);
        run(&mut scroller, &mut graph, 5.0);
        assert_eq!(place(&graph), 700.0);
    }

    #[test]
    fn fingers_pull_the_scene_past_its_end_and_it_springs_back() {
        let (mut graph, mut scroller) = (graph(), Scroller::default());
        scroller.on_fingers(&mut graph, POINTER, -10.0, FingerPhase::Started, true, 0.0);
        assert_eq!(place(&graph), 10.0);
        scroller.on_fingers(&mut graph, POINTER, 60.0, FingerPhase::Moved, true, 0.01);
        assert!((-30.0..-20.0).contains(&place(&graph)));
        scroller.on_fingers(&mut graph, POINTER, 0.0, FingerPhase::Ended, true, 0.02);
        let places = run(&mut scroller, &mut graph, 0.02);
        assert!(places.is_sorted() && places.len() < 60);
        assert_eq!(place(&graph), 0.0);
    }

    // Move the fingers down the contents at 1000 points per second from the time `at`, and lift them.
    fn flick(scroller: &mut Scroller, graph: &mut SceneGraph, coasts: bool, at: f64) {
        for i in 0..20 {
            let phase = if i == 0 { FingerPhase::Started } else { FingerPhase::Moved };
            scroller.on_fingers(graph, POINTER, -10.0, phase, coasts, at + 0.01 * i as f64);
        }
        scroller.on_fingers(graph, POINTER, 0.0, FingerPhase::Ended, coasts, at + 0.2);
    }

    #[test]
    fn a_flick_goes_on_without_the_fingers() {
        let (mut graph, mut scroller) = (graph(), Scroller::default());
        flick(&mut scroller, &mut graph, false, 0.0);
        assert_eq!(place(&graph), 200.0);
        let places = run(&mut scroller, &mut graph, 0.2);
        assert!(places.is_sorted() && (400.0..600.0).contains(&place(&graph)));
        // The next one reaches the end, goes a little past it, and comes back.
        flick(&mut scroller, &mut graph, false, 5.0);
        let places = run(&mut scroller, &mut graph, 5.2);
        let furthest = places.iter().copied().fold(0.0, f64::max);
        assert!((705.0..760.0).contains(&furthest));
        assert_eq!(place(&graph), 700.0);
    }

    #[test]
    fn macos_moves_the_scene_after_the_fingers_lift() {
        let (mut graph, mut scroller) = (graph(), Scroller::default());
        flick(&mut scroller, &mut graph, true, 0.0);
        assert!(!scroller.advance(&mut graph, 0.205));
        let mut furthest: f64 = 0.0;
        for i in 0..100 {
            let phase = if i == 0 { FingerPhase::Started } else { FingerPhase::Moved };
            let now = 0.21 + 0.01 * i as f64;
            assert!(scroller.on_fingers(&mut graph, POINTER, -10.0, phase, true, now));
            scroller.advance(&mut graph, now);
            furthest = furthest.max(place(&graph));
        }
        assert!((705.0..760.0).contains(&furthest));
        run(&mut scroller, &mut graph, 1.2);
        assert_eq!(place(&graph), 700.0);
        // Fingers that come back later move the scene again.
        scroller.on_fingers(&mut graph, POINTER, 5.0, FingerPhase::Started, true, 2.0);
        scroller.on_fingers(&mut graph, POINTER, 5.0, FingerPhase::Moved, true, 2.01);
        assert_eq!(place(&graph), 690.0);
    }

    #[test]
    fn julia_moves_the_scene_only_with_a_new_version() {
        let (mut graph, mut scroller) = (graph(), Scroller::default());
        scroller.on_wheel(&mut graph, POINTER, -2.0, 0.0);
        run(&mut scroller, &mut graph, 0.0);
        // An update that Julia made before it learned of the scroll.
        graph.apply(ServerMessage::UpsertScene { scene: contents(0.0, 700.0, 1) });
        assert_eq!(place(&graph), 60.0);
        graph.apply(ServerMessage::UpsertScene { scene: contents(0.0, 40.0, 1) });
        assert_eq!(place(&graph), 40.0);
        scroller.on_wheel(&mut graph, POINTER, 1.0, 5.0);
        graph.apply(ServerMessage::UpsertScene { scene: contents(300.0, 700.0, 2) });
        assert!(!scroller.advance(&mut graph, 5.01));
        assert_eq!(place(&graph), 300.0);
    }

    #[test]
    fn a_scene_that_holds_still_leaves_the_scroll_to_julia() {
        let mut graph = graph();
        let mut held = contents(0.0, 700.0, 1);
        held.scroll_area.as_mut().unwrap().held = true;
        graph.apply(ServerMessage::UpsertScene { scene: held });
        assert!(!Scroller::default().on_wheel(&mut graph, POINTER, -1.0, 0.0));
    }
}
