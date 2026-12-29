
/// Several fingers in one touchscreen report. The report has room for five
/// contacts; Apple's own `DigitizerReport` uses this layout.
impl<R: ReadWrite> UniversalHidServiceClient<R> {
    /// Send fingers as `(slot, x, y, down)` to the phone's own touchscreen.
    /// Every finger still down must appear in every report.
    pub async fn send_contacts(&mut self, contacts: &[(u8, u16, u16, bool)]) -> Result<(), HidError> {
        self.send_report(
            self.touch_service,
            build_contacts_report(contacts, default_timestamp()),
        )
        .await
    }
}

fn build_contacts_report(contacts: &[(u8, u16, u16, bool)], timestamp: u64) -> Vec<u8> {
    // The single-finger encoder starts its timestamp where a fifth identity goes.
    const MAX_CONTACTS: usize = 4;
    // The single-finger report always uses index two. Count up from there.
    const FIRST_INDEX: u8 = 2;
    let contacts = &contacts[..contacts.len().min(MAX_CONTACTS)];
    let mut r = vec![0u8; 58];
    r[..3].copy_from_slice(&[TOUCHSCREEN_REPORT_ID, contacts.len() as u8, 5]);
    for (i, &(slot, x, y, down)) in contacts.iter().enumerate() {
        let index = FIRST_INDEX + slot;
        let at = 3 + 5 * i;
        // Low bits hold the index, the top two mean touching and in range.
        r[at] = index | if down { 0xC0 } else { 0 };
        r[at + 1..at + 3].copy_from_slice(&x.to_le_bytes());
        r[at + 3..at + 5].copy_from_slice(&y.to_le_bytes());
        r[40 + i] = index;
    }
    r[44..50].copy_from_slice(&timestamp.to_le_bytes()[..6]);
    r
}

#[cfg(test)]
#[test]
fn contacts_extend_the_single_finger_report() {
    let point = TouchPoint::new(0x1234, 0x5678);
    for (down, state) in [(true, TouchContactState::Contact), (false, TouchContactState::Release)] {
        assert_eq!(
            build_contacts_report(&[(0, point.x, point.y, down)], 0x0102_0304_0506),
            build_touchscreen_report(state, point, Some(0x0102_0304_0506))
        );
    }
    let two = build_contacts_report(&[(0, 1, 2, true), (1, 3, 4, false)], 0);
    assert_eq!(two.len(), 58);
    assert_eq!(two[..13], [9, 2, 5, 0xC2, 1, 0, 2, 0, 0x03, 3, 0, 4, 0]);
    assert_eq!(two[40..44], [2, 3, 0, 0]);
}
