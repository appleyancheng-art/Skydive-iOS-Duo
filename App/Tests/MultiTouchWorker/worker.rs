include!("multi-touch.rs");
include!("landscape.rs");
use multi_touch::*;
use std::time::Duration;
use tokio::time::Instant;

const PENDING: i32 = 0;
const DONE: i32 = 1;
const UNAVAILABLE: i32 = -1;
const STOPPED: i32 = -2;
const UP: SkydiveContact = SkydiveContact { x: 0, y: 0, down: 0 };
fn at(x: u16) -> SkydiveContact { SkydiveContact { x, y: 9, down: 1 } }
fn begin(rows: &[SkydiveContact]) -> u64 {
    unsafe { skydive_touches_begin(rows.as_ptr(), 2, rows.len() / 2) }
}
async fn step(player: &mut Player, idle: bool) -> Vec<Contact> {
    let report = tokio::time::timeout(Duration::from_secs(1), player.next(idle)).await.expect("no report");
    player.sent();
    report
}

#[tokio::test(start_paused = true)]
async fn every_gesture_lifts_every_finger() {
    assert_eq!(begin(&[at(1), at(2)]), 0);
    let mut player = Player::new();
    drop(Player::new()); // Only the first session owns the slot.
    assert!(skydive_touches_available());

    // The second finger joins, lifts, and the first carries on alone.
    let id = begin(&[at(1), UP, at(2), at(5), at(3), UP, at(4), UP]);
    assert_ne!(id, 0);
    assert_eq!(begin(&[at(1), at(2)]), 0);
    assert_eq!(step(&mut player, true).await, [(0, 1, 9, true)]);
    let first = Instant::now();
    assert_eq!(step(&mut player, true).await, [(0, 2, 9, true), (1, 5, 9, true)]);
    assert_eq!(first.elapsed(), Duration::from_millis(16));
    assert_eq!(step(&mut player, true).await, [(0, 3, 9, true), (1, 5, 9, false)]);
    assert_eq!(step(&mut player, true).await, [(0, 4, 9, true)]);
    assert_eq!(skydive_touches_poll(id), PENDING);
    assert_eq!(step(&mut player, true).await, [(0, 4, 9, false)]);
    assert_eq!(skydive_touches_poll(id), DONE);

    // Waiting without a gesture, then dropping the future, loses nothing.
    assert!(tokio::time::timeout(Duration::from_millis(50), player.next(true)).await.is_err());

    // Cancelling and leaving the phone's screen both lift at once.
    for cancel in [true, false] {
        let id = begin(&[at(1), at(2), at(3), at(4)]);
        step(&mut player, true).await;
        if cancel { skydive_touches_cancel(id); }
        assert_eq!(step(&mut player, cancel).await, [(0, 1, 9, false), (1, 2, 9, false)]);
        assert_eq!(skydive_touches_poll(id), STOPPED);
    }
    // Another input command stops a gesture. A second stop does nothing.
    let id = begin(&[at(1), at(2), at(3), at(4)]);
    step(&mut player, true).await;
    assert_eq!(player.stop().len(), 2);
    player.sent();
    assert!(player.stop().is_empty());
    assert_eq!(skydive_touches_poll(id), STOPPED);

    // Never start on CarPlay, beside another finger, or late.
    for (idle, late) in [(false, 0), (true, 1300)] {
        let id = begin(&[at(1), at(2)]);
        tokio::time::advance(Duration::from_millis(late)).await;
        assert!(tokio::time::timeout(Duration::from_millis(50), player.next(idle)).await.is_err());
        assert_eq!(skydive_touches_poll(id), STOPPED);
    }
    for (fingers, steps) in [(1, 1), (5, 1), (2, 0), (2, 401)] {
        assert_eq!(unsafe { skydive_touches_begin([UP; 1000].as_ptr(), fingers, steps) }, 0);
    }

    // Fingers turn with a landscape image. An unknown direction refuses them.
    landscape::set(landscape::Turn::Quarter);
    begin(&[at(1), at(2)]);
    assert_eq!(step(&mut player, true).await, [(0, 9, u16::MAX - 1, true), (1, 9, u16::MAX - 2, true)]);
    step(&mut player, true).await;
    landscape::set(landscape::Turn::Unknown);
    assert_eq!(begin(&[at(1), at(2)]), 0);
    landscape::set(landscape::Turn::Upright);

    // A dropped session fails the request instead of leaving it pending.
    let id = begin(&[at(1), at(2)]);
    drop(player);
    assert_eq!(skydive_touches_poll(id), UNAVAILABLE);
    assert!(!skydive_touches_available());
}
