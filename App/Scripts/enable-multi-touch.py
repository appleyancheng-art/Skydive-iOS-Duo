"""Add multi-finger gestures to the disposable glide-pairing build tree.

Runs after enable-carplay.py: a gesture never starts while CarPlay is selected.
"""
from pathlib import Path

patches = Path(__file__).resolve().parents[1] / 'Patches'
src = Path('Rust/DeviceHubFFI/src')
hid = Path('Vendor/idevice/idevice/src/services/core_device/hid.rs')
hid.write_text(hid.read_text() + (patches / 'multi-touch-hid.rs').read_text())

protocol = src / 'protocol.rs'
text = protocol.read_text()
for before, after in [
    ("    let mut car = carplay::Screen::default();\n",
     "    let mut car = carplay::Screen::default();\n    let mut fingers = multi_touch::Player::new();\n"),
    ("""            tokio::select! {
                biased;
                _ = cancellation.changed() => break 'probe Ok(()),
                _ = &mut launches""", """            let idle = !cleanup.touch_active && !carplay::selected();
            tokio::select! {
                biased;
                _ = cancellation.changed() => break 'probe Ok(()),
                _ = &mut launches"""),
    ("""                    // The Home button always reaches the phone, never CarPlay.
""", """                    // Any other input ends a gesture first, with every finger lifted.
                    let lifted = fingers.stop();
                    if !lifted.is_empty() {
                        if let Err(error) = universal_hid.send_contacts(&lifted).await {
                            break 'probe Err(classify_hid_error(error, "touch_input"));
                        }
                    }
                    fingers.sent();
                    // The Home button always reaches the phone, never CarPlay.
"""),
    ("""                outcome = &mut capture => {
                    if let Err(failure) = outcome { break 'probe Err(failure); }
""", """                contacts = fingers.next(idle) => {
                    if let Err(error) = universal_hid.send_contacts(&contacts).await {
                        break 'probe Err(classify_hid_error(error, "touch_input"));
                    }
                    fingers.sent();
                }
                outcome = &mut capture => {
                    if let Err(failure) = outcome { break 'probe Err(failure); }
"""),
    ("    cleanup_inputs(&mut cleanup, &mut universal_hid, keyboard_service_id, &mut indigo_hid).await;\n    result\n",
     """    let lifted = fingers.stop();
    if !lifted.is_empty() {
        let _ = tokio::time::timeout(INPUT_CLEANUP_TIMEOUT, universal_hid.send_contacts(&lifted)).await;
    }
    cleanup_inputs(&mut cleanup, &mut universal_hid, keyboard_service_id, &mut indigo_hid).await;
    result
"""),
]:
    if text.count(before) != 1:
        raise SystemExit(f'Unexpected protocol.rs: {before.strip().splitlines()[0]}')
    text = text.replace(before, after)
protocol.write_text(text + '\ninclude!("multi_touch.rs");\n')
(src / 'multi_touch.rs').write_bytes((patches / 'multi-touch.rs').read_bytes())
