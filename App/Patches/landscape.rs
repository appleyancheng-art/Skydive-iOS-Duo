// iOS turns screenshots with the interface, but its touchscreen always counts
// from the upright phone. Turn input to match the image the app last received.
mod landscape {
    use std::sync::atomic::{AtomicI32, Ordering::SeqCst};

    /// How far the interface is turned, as iOS reports it for the main display.
    /// The phone's own orientation can differ: an app may force landscape.
    #[derive(Clone, Copy, PartialEq, Eq, Debug)]
    pub(super) enum Turn { Upright, Quarter, ThreeQuarters, Unknown }

    static CURRENT: AtomicI32 = AtomicI32::new(0);

    /// Degrees the latest image is turned: 0, 90 or 270. Negative means the
    /// direction is unknown and touches are dropped.
    #[unsafe(no_mangle)]
    pub extern "C" fn skydive_screen_turn() -> i32 { CURRENT.load(SeqCst) }

    /// Call before publishing the image it describes.
    pub(super) fn set(turn: Turn) {
        CURRENT.store(match turn {
            Turn::Upright => 0,
            Turn::Quarter => 90,
            Turn::ThreeQuarters => 270,
            Turn::Unknown => -1,
        }, SeqCst);
    }

    pub(super) fn current() -> Turn {
        match CURRENT.load(SeqCst) {
            0 => Turn::Upright,
            90 => Turn::Quarter,
            270 => Turn::ThreeQuarters,
            _ => Turn::Unknown,
        }
    }

    impl Turn {
        pub(super) fn named(name: &str) -> Self {
            match name {
                "rot90" => Self::Quarter,
                "rot270" => Self::ThreeQuarters,
                // The image is wide, so an upright answer is out of date.
                _ => Self::Unknown,
            }
        }

        /// The direction without an image to compare it with.
        pub(super) fn reported(name: &str) -> Self {
            if name == "rot0" { Self::Upright } else { Self::named(name) }
        }

        /// From a point in the image to the same point on the upright phone.
        pub(super) fn point(self, x: u16, y: u16) -> Option<(u16, u16)> {
            match self {
                Self::Upright => Some((x, y)),
                Self::Quarter => Some((y, u16::MAX - x)),
                Self::ThreeQuarters => Some((u16::MAX - y, x)),
                Self::Unknown => None,
            }
        }
    }

    /// Keeps one finger in the direction it started, even if the screen turns.
    #[cfg(test)]
    #[derive(Default)]
    pub(super) struct Finger { held: Option<Turn> }

    #[cfg(test)]
    impl Finger {
        /// Nothing means the event must be dropped.
        pub(super) fn turn(&mut self, starts: bool, ends: bool, on_car: bool) -> Option<Turn> {
            if starts {
                let now = if on_car { Turn::Upright } else { current() };
                self.held = (now != Turn::Unknown).then_some(now);
            }
            if ends { self.held.take() } else { self.held }
        }
    }
}
