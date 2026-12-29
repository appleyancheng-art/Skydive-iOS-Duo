"""Add clipboard typing to the disposable glide-pairing build tree."""
from pathlib import Path

patches = Path(__file__).resolve().parents[1] / 'Patches'
src = Path('Rust/DeviceHubFFI/src')


def edit(path, changes):
    text = path.read_text()
    for before, after in changes:
        if text.count(before) != 1:
            raise SystemExit(f'Unexpected {path.name}: {before.strip().splitlines()[0]}')
        text = text.replace(before, after)
    return text


service = Path('Vendor/idevice/idevice/src/services/core_device/pasteboard_service.rs')
service.write_text(service.read_text() + (patches / 'clipboard-restore.rs').read_text())

protocol = src / 'protocol.rs'
text = edit(protocol, [
    # iOS drops tunnel packets of about 10 KB, so long text or an image would
    # be resent until the connection failed. This only limits outgoing packets.
    ('    adapter.set_mss(maximum_segment_size);\n', '    adapter.set_mss(maximum_segment_size.min(1220));\n'),
    ('    tokio::pin!(launches);\n', '''    tokio::pin!(launches);
    let pastes = clipboard_paste::serve(adapter.clone(), handshake.clone());
    tokio::pin!(pastes);
'''),
    ('                _ = &mut launches => unreachable!("launch worker never completes"),\n',
     '''                _ = &mut launches => unreachable!("launch worker never completes"),
                _ = &mut pastes => unreachable!("clipboard worker never completes"),
'''),
    # iOS types a plain letter when Command arrives in the same report as the
    # key. Press it first and release it last, as a person would.
    ('''            sink.replace(keyboard_usages(&next)?)
                .await
                .map_err(|error| classify_hid_error(error, "keyboard_input"))?;
            cleanup.pressed_keys = next;
            tokio::time::sleep(INPUT_TAP_HOLD).await;
''', '''            let mut held = keyboard_usages(&previous)?;
            if modifiers & COMMAND_MODIFIER != 0 {
                for bit in (0..8).filter(|bit| modifiers & (1 << bit) != 0) {
                    held.insert(KeyboardUsage::new(0xE0 + bit)
                        .map_err(|error| classify_hid_error(error.into(), "keyboard_input"))?);
                }
                cleanup.pressed_keys = next.clone();
                sink.replace(held.clone())
                    .await
                    .map_err(|error| classify_hid_error(error, "keyboard_input"))?;
                tokio::time::sleep(INPUT_TAP_HOLD).await;
            }
            sink.replace(keyboard_usages(&next)?)
                .await
                .map_err(|error| classify_hid_error(error, "keyboard_input"))?;
            cleanup.pressed_keys = next;
            tokio::time::sleep(INPUT_TAP_HOLD).await;
            if modifiers & COMMAND_MODIFIER != 0 {
                sink.replace(held)
                    .await
                    .map_err(|error| classify_hid_error(error, "keyboard_input"))?;
                tokio::time::sleep(INPUT_TAP_HOLD).await;
            }
'''),
    ('const INPUT_TAP_HOLD: Duration = Duration::from_millis(50);\n',
     'const INPUT_TAP_HOLD: Duration = Duration::from_millis(50);\nconst COMMAND_MODIFIER: u8 = 0x08;\n'),
])
test = '''    #[tokio::test]
    async fn semantic_taps_emit_ordered_edges_and_retain_failed_releases_for_cleanup() {
'''
if text.count(test) != 1:
    raise SystemExit('Unexpected keyboard tests')
text = text.replace(test, '''    #[tokio::test]
    async fn command_is_held_around_the_key() {
        let mut cleanup = InputCleanupState::default();
        let mut keyboard = MockKeyboardStateSink::default();
        let paste = KeyboardIntent::Tap { usage: 0x19, modifiers: COMMAND_MODIFIER };
        handle_keyboard_intent_with_sink(paste, &mut cleanup, &mut keyboard).await.unwrap();
        assert_eq!(keyboard.attempts, vec![vec![0xE3], vec![0x19, 0xE3], vec![0xE3], vec![]]);
        assert!(cleanup.pressed_keys.is_empty());

        // A failure at any edge leaves the chord marked for release.
        for edge in 2..=4 {
            let mut cleanup = InputCleanupState::default();
            let mut keyboard = MockKeyboardStateSink { fail_at: Some(edge), ..Default::default() };
            let paste = KeyboardIntent::Tap { usage: 0x19, modifiers: COMMAND_MODIFIER };
            assert!(handle_keyboard_intent_with_sink(paste, &mut cleanup, &mut keyboard).await.is_err());
            assert!(!cleanup.pressed_keys.is_empty());
        }
    }

''' + test)
protocol.write_text(text + '\ninclude!("clipboard_paste.rs");\n')
(src / 'clipboard_paste.rs').write_bytes((patches / 'clipboard-paste.rs').read_bytes())
