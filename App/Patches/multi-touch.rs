// Play one gesture with several fingers on the phone's own screen. The app
// supplies every finger's position per step. However it ends, all fingers lift.
mod multi_touch {
    use std::collections::VecDeque;
    use std::sync::Mutex;
    use std::time::Duration;

    use tokio::{sync::Notify, time::{Instant, sleep_until}};

    static WAKE: Notify = Notify::const_new();

    const PENDING: i32 = 0;
    const DONE: i32 = 1;
    const UNAVAILABLE: i32 = -1;
    /// Refused or stopped early. Any finger that was down has been lifted.
    const STOPPED: i32 = -2;

    const MAX_FINGERS: usize = 4;
    const MAX_STEPS: usize = 400;
    const STEP: Duration = Duration::from_millis(16);
    /// A gesture chosen for an older screen must not start late.
    const EXPIRES: Duration = Duration::from_millis(1200);

    /// One finger at one step. Zero `down` means it isn't touching.
    #[repr(C)]
    #[derive(Clone, Copy)]
    pub struct SkydiveContact { pub x: u16, pub y: u16, pub down: u16 }

    /// Finger slot, position and whether it is touching.
    pub(super) type Contact = (u8, u16, u16, bool);
    type Step = Vec<Option<(u16, u16)>>;

    struct Request {
        turn: super::landscape::Turn,
        id: u64,
        steps: Option<VecDeque<Step>>,
        created: Instant,
        cancelled: bool,
        status: i32,
    }
    static SLOT: Mutex<(bool, u64, Option<Request>)> = Mutex::new((false, 0, None));

    /// Queue `steps` rows of `fingers` contacts, 16 ms apart. Zero means no
    /// session can take it, one is still running or the gesture isn't valid.
    ///
    /// # Safety
    /// `contacts` must point to `fingers * steps` readable values.
    #[unsafe(no_mangle)]
    pub unsafe extern "C" fn skydive_touches_begin(
        contacts: *const SkydiveContact, fingers: usize, steps: usize,
    ) -> u64 {
        if contacts.is_null() || !(2..=MAX_FINGERS).contains(&fingers) || !(1..=MAX_STEPS).contains(&steps) {
            return 0;
        }
        let all = unsafe { std::slice::from_raw_parts(contacts, fingers * steps) };
        // The app counts from the image it saw, which may be landscape.
        let turn = super::landscape::current();
        if turn == super::landscape::Turn::Unknown { return 0; }
        let steps: VecDeque<Step> = all.chunks(fingers)
            .map(|row| row.iter().map(|c| if c.down != 0 { turn.point(c.x, c.y) } else { None }).collect())
            .collect();
        let Ok(mut slot) = SLOT.lock() else { return 0 };
        let busy = slot.2.as_ref().is_some_and(|r| r.status == PENDING);
        if !slot.0 || busy { return 0; }
        slot.1 = slot.1.wrapping_add(1).max(1);
        slot.2 = Some(Request { turn, id: slot.1, steps: Some(steps), created: Instant::now(),
                                cancelled: false, status: PENDING });
        WAKE.notify_one();
        slot.1
    }

    /// Zero running, one finished, negative refused or stopped early.
    #[unsafe(no_mangle)]
    pub extern "C" fn skydive_touches_poll(id: u64) -> i32 {
        let Ok(slot) = SLOT.lock() else { return UNAVAILABLE };
        slot.2.as_ref().filter(|r| r.id == id).map_or(UNAVAILABLE, |r| r.status)
    }

    /// Lift every finger at the next step. Harmless once finished.
    #[unsafe(no_mangle)]
    pub extern "C" fn skydive_touches_cancel(id: u64) {
        if let Ok(mut slot) = SLOT.lock() {
            if let Some(r) = slot.2.as_mut().filter(|r| r.id == id) { r.cancelled = true; }
        }
    }

    /// Whether a paired session can play gestures.
    #[unsafe(no_mangle)]
    pub extern "C" fn skydive_touches_available() -> bool {
        SLOT.lock().is_ok_and(|slot| slot.0)
    }

    struct Active {
        turn: super::landscape::Turn,
        id: u64,
        steps: VecDeque<Step>,
        due: Instant,
        down: Step,
        status: i32,
    }

    /// Owned by the session's input loop. Dropping it fails a pending request.
    pub(super) struct Player { owner: bool, active: Option<Active> }

    impl Player {
        pub(super) fn new() -> Self {
            let owner = SLOT.lock().is_ok_and(|mut slot| {
                let free = !slot.0;
                if free { slot.0 = true; slot.2 = None; }
                free
            });
            Self { owner, active: None }
        }

        /// The next report to send. `idle` is false while another finger is
        /// down or CarPlay is selected, which refuses or stops a gesture.
        /// Dropping this future never loses a step.
        pub(super) async fn next(&mut self, idle: bool) -> Vec<Contact> {
            if !self.owner { return std::future::pending().await; }
            loop {
                if let Some(active) = &self.active {
                    sleep_until(active.due).await;
                    let report = if idle && active.turn == super::landscape::current() && !cancelled(active.id) { self.advance() } else { self.stop() };
                    if !report.is_empty() { return report; }
                    // Nothing to send: no finger is down at this step.
                    self.sent();
                    continue;
                }
                if !self.pick(idle) { WAKE.notified().await; }
            }
        }

        fn pick(&mut self, idle: bool) -> bool {
            let Ok(mut slot) = SLOT.lock() else { return false };
            let Some(r) = slot.2.as_mut() else { return false };
            let Some(steps) = r.steps.take() else { return false };
            if !idle || r.turn != super::landscape::current() || r.cancelled || r.created.elapsed() > EXPIRES {
                r.status = STOPPED;
                return false;
            }
            let fingers = steps.front().map_or(0, Vec::len);
            self.active = Some(Active { turn:r.turn, id: r.id, steps, due: Instant::now(),
                                        down: vec![None; fingers], status: DONE });
            true
        }

        fn advance(&mut self) -> Vec<Contact> {
            let Some(active) = &mut self.active else { return vec![] };
            let Some(step) = active.steps.pop_front() else { return self.lift() };
            active.due = (active.due + STEP).max(Instant::now());
            let mut report = vec![];
            for (slot, (now, before)) in step.iter().zip(&active.down).enumerate() {
                match (now, before) {
                    (Some((x, y)), _) => report.push((slot as u8, *x, *y, true)),
                    (None, Some((x, y))) => report.push((slot as u8, *x, *y, false)),
                    (None, None) => {}
                }
            }
            active.down = step;
            report
        }

        fn lift(&mut self) -> Vec<Contact> {
            let Some(active) = &mut self.active else { return vec![] };
            active.steps.clear();
            active.down.iter_mut().enumerate()
                .filter_map(|(slot, p)| p.take().map(|(x, y)| (slot as u8, x, y, false)))
                .collect()
        }

        /// End the gesture now. Send the returned report, then call `sent`.
        pub(super) fn stop(&mut self) -> Vec<Contact> {
            if let Some(active) = &mut self.active { active.status = STOPPED; }
            self.lift()
        }

        /// Call once a report was delivered. Finishes after the last lift.
        pub(super) fn sent(&mut self) {
            let Some(active) = &self.active else { return };
            if !active.steps.is_empty() || active.down.iter().any(Option::is_some) { return; }
            if let Ok(mut slot) = SLOT.lock() {
                if let Some(r) = slot.2.as_mut().filter(|r| r.id == active.id) { r.status = active.status; }
            }
            self.active = None;
        }
    }

    impl Drop for Player {
        fn drop(&mut self) {
            if !self.owner { return; }
            if let Ok(mut slot) = SLOT.lock() {
                slot.0 = false;
                slot.2 = None;
            }
        }
    }

    fn cancelled(id: u64) -> bool {
        SLOT.lock().map_or(true, |slot| slot.2.as_ref().is_none_or(|r| r.id != id || r.cancelled))
    }
}
