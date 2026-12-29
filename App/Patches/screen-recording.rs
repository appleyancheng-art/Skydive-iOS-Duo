/// While the app receives the phone's screen from an iOS screen recording, taking
/// screenshots as well would only cost memory. The app reports each recorded
/// frame, so screenshots return by themselves soon after the recording stops.
mod screen_recording {
    use super::{DhDisplayGeometry, landscape::Turn};
    use std::sync::{LazyLock, atomic::{AtomicU64, Ordering::SeqCst}};
    use std::time::{Duration, Instant};

    const LAPSE: u64 = 1000;
    /// How often to check which way the interface faces.
    pub(super) const PAUSE: Duration = Duration::from_millis(100);

    static CLOCK: LazyLock<Instant> = LazyLock::new(Instant::now);
    // Milliseconds plus one, so that zero means there is no recording.
    static LAST: AtomicU64 = AtomicU64::new(0);

    fn now() -> u64 { CLOCK.elapsed().as_millis() as u64 + 1 }

    /// True for each recorded frame. False brings screenshots back at once.
    #[unsafe(no_mangle)]
    pub extern "C" fn skydive_screen_recorded(on: bool) { LAST.store(if on { now() } else { 0 }, SeqCst); }

    fn fresh(last: u64, now: u64) -> bool { last > 0 && now.saturating_sub(last) < LAPSE }

    pub(super) fn active() -> bool { fresh(LAST.load(SeqCst), now()) }

    /// The screen's new shape if this turn changes it. Screenshots report their own
    /// shape; without them the app would place touches on the old one.
    pub(super) fn reshaped(last: DhDisplayGeometry, turn: Turn) -> Option<DhDisplayGeometry> {
        let wide = match turn {
            Turn::Upright => false,
            Turn::Quarter | Turn::ThreeQuarters => true,
            Turn::Unknown => return None,
        };
        ((last.pixel_width > last.pixel_height) != wide).then_some(DhDisplayGeometry {
            pixel_width: last.pixel_height, pixel_height: last.pixel_width, ..last
        })
    }

    #[cfg(test)]
    #[test]
    fn the_shape_follows_the_turn() {
        let upright = DhDisplayGeometry { pixel_width: 1320, pixel_height: 2868, orientation: 1,
            non_flat_orientation: 1, orientation_locked: 0, reserved: [0; 7] };
        let size = |g: Option<DhDisplayGeometry>| g.map(|g| (g.pixel_width, g.pixel_height));
        assert_eq!(size(reshaped(upright, Turn::Upright)), None);
        assert_eq!(size(reshaped(upright, Turn::Unknown)), None);
        let wide = reshaped(upright, Turn::Quarter).unwrap();
        assert_eq!(size(Some(wide)), Some((2868, 1320)));
        assert_eq!(size(reshaped(wide, Turn::ThreeQuarters)), None);
        assert_eq!(size(reshaped(wide, Turn::Upright)), Some((1320, 2868)));
    }

    #[cfg(test)]
    #[test]
    fn a_recording_lapses_by_itself() {
        assert!(!fresh(0, 5));
        assert!(fresh(5, 5) && fresh(5, 1004));
        assert!(!fresh(5, 1005));
        skydive_screen_recorded(true);
        assert!(active());
        skydive_screen_recorded(false);
        assert!(!active());
    }
}
