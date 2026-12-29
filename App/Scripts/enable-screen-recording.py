"""Pause screenshots while an iOS screen recording supplies the screen.

Runs after enable-capture-recovery.
"""
from pathlib import Path

patch = Path(__file__).resolve().parents[1] / 'Patches/screen-recording.rs'
src = Path('Rust/DeviceHubFFI/src')
protocol = src / 'protocol.rs'
text = protocol.read_text()
changes = [
    # Only after a first screenshot: it proves that the paired session works.
    ('            // Reuse the service between frames. Reconnect if iOS closes it.\n            let dimensions = match',
     '''            if let Some(last) = shape.get().filter(|_| !on_car && screen_recording::active()) {
                let now = turn.now().await;
                // Report the new shape first. The app uses frames only once the turn is set.
                if let Some(next) = screen_recording::reshaped(last, now) {
                    emitter.display_geometry(next)?;
                    shape.set(Some(next));
                }
                landscape::set(now);
                tokio::time::sleep(screen_recording::PAUSE).await;
                return Ok(());
            }
            // Reuse the service between frames. Reconnect if iOS closes it.
            let dimensions = match'''),
    ('    let seen_screen = std::cell::Cell::new(false);\n',
     '    let seen_screen = std::cell::Cell::new(false);\n    let shape = std::cell::Cell::new(None::<DhDisplayGeometry>);\n'),
    ('            seen_screen.set(true);\n', '            seen_screen.set(true);\n            if !on_car { shape.set(Some(geometry)); }\n'),
    ('failure, carplay::selected, async || {', 'failure, || carplay::selected() || screen_recording::active(), async || {'),
]
for old, new in changes:
    if text.count(old) != 1:
        raise SystemExit(f'Unexpected protocol.rs: {old.strip().splitlines()[0]}')
    text = text.replace(old, new)
protocol.write_text(text + '\ninclude!("screen_recording.rs");\n')
(src / 'screen_recording.rs').write_bytes(patch.read_bytes())
