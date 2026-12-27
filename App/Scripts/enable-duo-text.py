"""Add a scoped pasteboard worker and ordered paste to the pinned build copy."""
from pathlib import Path
src = Path("Rust/DeviceHubFFI/src")
p = src / "protocol.rs"
s = p.read_text()
for anchor, addition in [
    ("    tokio::pin!(launches);", """
    let text_writes = duo_text::serve(adapter.clone(), handshake.clone());
    tokio::pin!(text_writes);"""),
    ('                _ = &mut launches => unreachable!("launch worker never completes"),',
     '\n                _ = &mut text_writes => unreachable!("text worker never completes"),'),
    ("    let previous = cleanup.pressed_keys.clone();", """
    if matches!(intent, KeyboardIntent::Tap {
        usage: duo_keyboard::V,
        modifiers: duo_keyboard::COMMAND_MASK,
    }) {
        return duo_keyboard::paste(cleanup, sink).await;
    }"""),
]:
    if s.count(anchor) != 1:
        raise SystemExit("Unexpected control loop or keyboard handler in pinned dependency")
    s = s.replace(anchor, anchor + addition)
for name in ["duo-text", "duo-keyboard"]:
    target = name.replace("-", "_") + ".rs"
    (src / target).write_bytes((Path(__file__).resolve().parents[1] / "Patches" / (name + ".rs")).read_bytes())
    s += '\ninclude!("' + target + '");\n'
p.write_text(s)
