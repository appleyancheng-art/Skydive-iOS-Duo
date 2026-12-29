
/// iOS closes its screenshot service when the whole phone runs short of memory,
/// for example while a large app opens. It returns by itself, so keep the paired
/// session and try again instead of ending it.
mod capture_recovery {
    use std::{sync::atomic::{AtomicBool, Ordering::SeqCst}, time::Duration};

    /// How often a held loop looks again.
    pub(super) const HELD: Duration = Duration::from_millis(50);
    static HOLD: AtomicBool = AtomicBool::new(false);

    /// Take no screenshots while the VPN changes networks. For a moment its address is
    /// gone, and the connection to the phone only survives if neither end sends.
    #[unsafe(no_mangle)]
    pub extern "C" fn skydive_capture_hold(on: bool) { HOLD.store(on, SeqCst); }

    pub(super) fn held() -> bool { HOLD.load(SeqCst) }

    const LIMIT: Duration = Duration::from_secs(20);
    // Report a locked or unavailable phone soon when a session is starting.
    const FIRST: Duration = Duration::from_secs(3);

    pub(super) fn limit(seen_screen: bool) -> Duration { if seen_screen { LIMIT } else { FIRST } }

    // Each capture briefly needs a lot of memory. Wait longer after each failure.
    const PAUSES: [u64; 4] = [250, 500, 1000, 1500];
    // iOS can hold back a restart, so give up on one try and make another.
    const ATTEMPT: Duration = Duration::from_secs(6);

    /// Nothing means `stopped` ended the wait. An error is the last failure.
    pub(super) async fn retry<T, E>(
        limit: Duration,
        first: E,
        stopped: impl Fn() -> bool,
        mut attempt: impl AsyncFnMut() -> Result<T, E>,
    ) -> Result<Option<T>, E> {
        let deadline = tokio::time::Instant::now() + limit;
        let mut failure = first;
        for pause in PAUSES.into_iter().chain(std::iter::repeat(PAUSES[3])) {
            let next = tokio::time::Instant::now() + Duration::from_millis(pause);
            if next >= deadline { break; }
            tokio::time::sleep_until(next).await;
            if stopped() { return Ok(None); }
            match tokio::time::timeout_at(deadline.min(next + ATTEMPT), attempt()).await {
                Ok(Ok(value)) => return Ok(Some(value)),
                Ok(Err(error)) => failure = error,
                Err(_) => {}
            }
        }
        Err(failure)
    }
}

#[cfg(test)]
#[tokio::test]
async fn capture_recovers_from_a_closed_service() {
    use capture_recovery::retry;
    let long = Duration::from_secs(5);
    // Two failures, then a picture.
    let mut calls = 0;
    let result = retry(long, 0, || false, async || { calls += 1; if calls < 3 { Err(calls) } else { Ok("frame") } }).await;
    assert_eq!((result, calls), (Ok(Some("frame")), 3));
    // It gives up in time with the last failure, also when a try never answers.
    let started = std::time::Instant::now();
    let mut calls = 0;
    assert_eq!(retry::<(), _>(Duration::from_millis(900), 0, || false, async || { calls += 1; Err(calls) }).await, Err(2));
    assert_eq!(retry::<(), _>(Duration::from_millis(400), 7, || false, async || std::future::pending().await).await, Err(7));
    assert!(started.elapsed() < Duration::from_secs(3));
    // Switching to CarPlay ends the wait without touching the phone's screen.
    assert_eq!(retry::<(), i32>(long, 0, || true, async || panic!("not needed")).await, Ok(None));
}
