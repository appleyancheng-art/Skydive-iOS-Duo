"""Keep the session when iOS closes its screenshot service. Runs after enable-landscape."""
from pathlib import Path

patch = Path(__file__).resolve().parents[1] / 'Patches/capture-recovery.rs'
src = Path('Rust/DeviceHubFFI/src')
protocol = src / 'protocol.rs'
text = protocol.read_text()
before = '''                Err(_) => {
                    screen = open_screenshot_service(readiness, adapter, handshake).await?;
                    read_probe_frame(&mut screen, emitter, None, Some(&mut turn)).await?
                }
'''
after = '''                Err(failure) => {
                    let recovered = capture_recovery::retry(capture_recovery::limit(seen_screen.get()), failure, carplay::selected, async || {
                        screen = open_screenshot_service(readiness, adapter, handshake).await?;
                        read_probe_frame(&mut screen, emitter, None, Some(&mut turn)).await
                    }).await?;
                    let Some(dimensions) = recovered else { return Ok(()) };
                    dimensions
                }
'''
changes = [
    (before, after),
    ('        let capture = async {\n', '''        let capture = async {
            if capture_recovery::held() {
                tokio::time::sleep(capture_recovery::HELD).await;
                return Ok(());
            }
'''),
    ('    let mut turn = ScreenTurn::new(adapter.clone(), handshake.clone());\n',
     '    let mut turn = ScreenTurn::new(adapter.clone(), handshake.clone());\n    let seen_screen = std::cell::Cell::new(false);\n'),
    ('            emitter.display_geometry(geometry)?;\n            if on_car',
     '            emitter.display_geometry(geometry)?;\n            seen_screen.set(true);\n            if on_car'),
]
for old, new in changes:
    if text.count(old) != 1:
        raise SystemExit(f'Unexpected protocol.rs: {old.strip().splitlines()[0]}')
    text = text.replace(old, new)
protocol.write_text(text + '\ninclude!("capture_recovery.rs");\n')
(src / 'capture_recovery.rs').write_bytes(patch.read_bytes())
