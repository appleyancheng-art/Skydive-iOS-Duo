#!/bin/bash
# Offline regression pass. No device, Apple ID, speech, user clipboard or network service.
set -euo pipefail
cd "$(dirname "$0")/.."
export CARGO_NET_OFFLINE=true
export RUSTUP_TOOLCHAIN=1.95.0
export PYTHONDONTWRITEBYTECODE=1
lock=".build/glide-pairing/Rust/Cargo.lock"
if [[ ! -f "$lock" ]]; then
  echo "Prepare the pinned native project with Scripts/build-glide-pairing.sh first." >&2
  exit 1
fi
python3 Scripts/test-bootstrap.py
swift test --disable-automatic-resolution --skip-update
swift test --package-path Runtime --disable-automatic-resolution --skip-update
cargo test --offline --locked --manifest-path ".build/glide-pairing/Rust/Cargo.toml" -p device-hub-ffi --lib
for name in duo-text message-send live gestures clipboard-worker multi-touch launch-worker audio pilot-audio renderer pilot-renderer reconnect diagnostics screen-recording login glide glass; do
  echo "== $name =="
  bash "Scripts/test-$name.sh"
  echo "OK $name"
done
echo "Duo 84 offline regression passed."
