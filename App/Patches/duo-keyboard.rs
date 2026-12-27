// Build 82. The on-device keyboard uses a bitmap of the entire held set.
// Make the Command edge visible BEFORE the V edge. A single {Cmd,V} report
// from rest can deliver just "v". The third report releases Command with V
// still held; it does not press V a second time. See the device trace in
// https://github.com/ipbtools/ipb/blob/main/docs/protocol.md#literal-focused-paste--actual-effect-evidence
mod duo_keyboard {
    use super::*;

    pub(super) const V: u16 = 0x19;
    pub(super) const COMMAND_MASK: u8 = 0x08;
    const LEFT_COMMAND: u16 = 0xe3;

    pub(super) async fn paste(
        cleanup: &mut InputCleanupState,
        sink: &mut impl KeyboardStateSink,
    ) -> Result<(), PublicFailure> {
        if !cleanup.pressed_keys.is_empty() || cleanup.touch_active || !cleanup.pressed_buttons.is_empty() {
            return Err(invalid_keyboard_transition());
        }
        let edges: [(&[u16], u64); 4] = [
            (&[LEFT_COMMAND], 42),
            (&[LEFT_COMMAND, V], 48),
            (&[V], 20),
            (&[], 0),
        ];
        for (held, delay) in edges {
            let state: BTreeMap<u16, u8> = held.iter().map(|&key| (key, 0)).collect();
            let report = keyboard_usages(&state)?;
            // If a write is cancelled or loses its reply, teardown must
            // still release the keyboard, even during the final empty write.
            if !state.is_empty() { cleanup.pressed_keys = state; }
            if let Err(error) = sink.replace(report).await {
                // Only key-up cleanup. No automatic second paste or plain V.
                if sink.replace(BTreeSet::new()).await.is_ok() {
                    cleanup.pressed_keys.clear();
                }
                return Err(classify_hid_error(error, "keyboard_input"));
            }
            if held.is_empty() { cleanup.pressed_keys.clear(); }
            if delay != 0 { tokio::time::sleep(Duration::from_millis(delay)).await; }
        }
        Ok(())
    }

    #[cfg(test)]
    mod tests {
        use super::*;
        use idevice::core_device::build_keyboard_report;

        #[derive(Default)]
        struct Capture {
            reports: Vec<Vec<u8>>,
            fail_at: Option<usize>,
            sticky: bool,
        }
        impl KeyboardStateSink for Capture {
            async fn replace(&mut self, pressed: BTreeSet<KeyboardUsage>) -> Result<(), HidError> {
                // Use the driver's actual 39-byte wire encoder, not a mock of Swift modifiers.
                self.reports.push(build_keyboard_report(pressed));
                if self.fail_at.is_some_and(|n| self.reports.len() == n || (self.sticky && self.reports.len() > n)) {
                    return Err(HidError::Device(IdeviceError::ServiceNotFound));
                }
                Ok(())
            }
        }
        fn chord() -> KeyboardIntent { KeyboardIntent::Tap { usage: V, modifiers: COMMAND_MASK } }
        fn held(report: &[u8]) -> Vec<u16> {
            assert_eq!(report.len(), 39);
            (0..240u16).filter(|&k| report[1 + usize::from(k) / 8] & (1u8 << (k % 8)) != 0).collect()
        }
        fn verify_v_edges(reports: &[Vec<u8>]) -> usize {
            let mut prev = Vec::new();
            let mut count = 0;
            for report in reports {
                let next = held(report);
                if next.contains(&V) && !prev.contains(&V) {
                    assert!(prev.contains(&LEFT_COMMAND) && next.contains(&LEFT_COMMAND));
                    count += 1;
                }
                assert!(!next.contains(&0x28)); // Return is never synthesized by paste.
                prev = next;
            }
            count
        }
        #[tokio::test]
        async fn paste_wire_has_one_v_down_preceded_by_command() {
            let mut cleanup = InputCleanupState::default();
            let mut c = Capture::default();
            handle_keyboard_intent_with_sink(chord(), &mut cleanup, &mut c).await.unwrap();
            let states: Vec<_> = c.reports.iter().map(|r| held(r)).collect();
            assert_eq!(states, vec![vec![0xe3],vec![0x19,0xe3],vec![0x19],vec![]]);
            assert_eq!(verify_v_edges(&c.reports), 1);
            assert!(cleanup.release_plan().is_empty());
        }
        #[tokio::test]
        async fn failure_at_each_edge_only_attempts_cleanup() {
            for n in 1..=4 {
                let mut cleanup = InputCleanupState::default();
                let mut c = Capture { fail_at:Some(n), ..Default::default() };
                assert!(handle_keyboard_intent_with_sink(chord(), &mut cleanup, &mut c).await.is_err());
                assert_eq!(c.reports.len(),n+1);
                assert!(held(c.reports.last().unwrap()).is_empty());
                assert!(verify_v_edges(&c.reports) <= 1);
                assert!(cleanup.release_plan().is_empty());
            }
            let mut cleanup = InputCleanupState::default();
            let mut c = Capture { fail_at:Some(4), sticky:true, ..Default::default() };
            assert!(handle_keyboard_intent_with_sink(chord(), &mut cleanup, &mut c).await.is_err());
            assert_eq!(cleanup.release_plan(), vec![InputReleaseAction::Keyboard]);
        }
        #[tokio::test]
        async fn paste_does_not_take_over_a_held_key_or_touch() {
            let mut cleanup = InputCleanupState { touch_active:true, ..Default::default() };
            let mut c = Capture::default();
            assert!(handle_keyboard_intent_with_sink(chord(), &mut cleanup, &mut c).await.is_err());
            cleanup.touch_active = false;
            cleanup.pressed_keys.insert(0x04, 0);
            assert!(handle_keyboard_intent_with_sink(chord(), &mut cleanup, &mut c).await.is_err());
            assert!(c.reports.is_empty());
            assert_eq!(cleanup.pressed_keys.len(), 1);
        }
        #[tokio::test]
        async fn ordinary_v_and_return_stay_ordinary_taps() {
            for k in [V, 0x28, 0x04, 0x1e] {
                let mut cleanup = InputCleanupState::default();
                let mut c = Capture::default();
                let key = KeyboardIntent::Tap { usage:k, modifiers:0 };
                handle_keyboard_intent_with_sink(key, &mut cleanup, &mut c).await.unwrap();
                assert_eq!(c.reports.len(),2);
                assert_eq!(held(&c.reports[0]),vec![k]);
                assert!(held(&c.reports[1]).is_empty());
                assert!(cleanup.pressed_keys.is_empty());
            }
        }
    }
}
