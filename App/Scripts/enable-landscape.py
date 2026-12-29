"""Add landscape control to the disposable glide-pairing build tree.

Runs last: it wraps the capture and touch paths the other scripts add.
"""
from pathlib import Path

patches = Path(__file__).resolve().parents[1] / 'Patches'
src = Path('Rust/DeviceHubFFI/src')
protocol = src / 'protocol.rs'
text = protocol.read_text()
for before, after in [
    ('    display: Option<&str>,\n) -> Result<crate::png::PngDimensions, PublicFailure> {',
     '    display: Option<&str>,\n    turn: Option<&mut ScreenTurn>,\n) -> Result<crate::png::PngDimensions, PublicFailure> {'),
    # The app must never see a wide image before its direction is known.
    ('    emitter.screenshot(screenshot, dimensions)?;\n    Ok(dimensions)\n}\n\n// Phone Probe',
     '    if let Some(turn) = turn { turn.note(dimensions).await; }\n    emitter.screenshot(screenshot, dimensions)?;\n    Ok(dimensions)\n}\n\n// Phone Probe'),
    ('read_probe_frame(&mut screenshot_client, emitter, None)', 'read_probe_frame(&mut screenshot_client, emitter, None, None)'),
    ('read_probe_frame(&mut screen, emitter, display)',
     'read_probe_frame(&mut screen, emitter, display, (!on_car).then_some(&mut turn))'),
    ('read_probe_frame(&mut screen, emitter, None).await?', 'read_probe_frame(&mut screen, emitter, None, Some(&mut turn)).await?'),
    ('    let mut car = carplay::Screen::default();\n',
     '    let mut car = carplay::Screen::default();\n    let mut turn = ScreenTurn::new(adapter.clone(), handshake.clone());\n    let mut finger = landscape::Finger::default();\n'),
    # The list of screens also names the car's.
    ('        let on_car = carplay::selected();\n',
     '        let on_car = carplay::selected();\n        if on_car && car.needs_display() { car.found(turn.car_display().await); }\n'),
    # Every image is already the right way up, however the phone is held.
    ('''            if on_car {
                geometry.orientation = DhOrientation::Portrait as u32;
                geometry.non_flat_orientation = DhOrientation::Portrait as u32;
            }
''', '''            geometry.orientation = DhOrientation::Portrait as u32;
            geometry.non_flat_orientation = DhOrientation::Portrait as u32;
'''),
    ('''                    if let Err(failure) = handle_control_command(command, None, 0,
                        &mut universal_hid, keyboard,''', '''                    let command = match command {
                        ControlCommand::Touch(intent) => {
                            match upright_touch(intent, &mut finger, carplay::selected()) {
                                Some(intent) => ControlCommand::Touch(intent),
                                None => continue,
                            }
                        }
                        other => other,
                    };
                    if let Err(failure) = handle_control_command(command, None, 0,
                        &mut universal_hid, keyboard,'''),
]:
    if text.count(before) != 1:
        raise SystemExit(f'Unexpected protocol.rs: {before.strip().splitlines()[0]}')
    text = text.replace(before, after)
protocol.write_text(text + '\ninclude!("landscape.rs");\ninclude!("screen_turn.rs");\n')
(src / 'landscape.rs').write_bytes((patches / 'landscape.rs').read_bytes())
(src / 'screen_turn.rs').write_bytes((patches / 'screen-turn.rs').read_bytes())
