#!/bin/bash
# Exercise the production clipboard worker with a simulated phone and clock.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/src"
cp Tests/ClipboardWorker/worker.rs "$tmp/src/lib.rs"
cp Patches/clipboard-paste.rs "$tmp/src/"
cat > "$tmp/Cargo.toml" <<'EOF'
[package]
name = "clipboard-check"
version = "0.1.0"
edition = "2024"
[dependencies]
zeroize = "1.9"
tokio = { version = "1.53.1", features = ["sync", "rt", "time", "macros", "test-util"] }
EOF
cp .build/glide-pairing/Rust/Cargo.lock "$tmp/Cargo.lock"
cargo test --offline --manifest-path "$tmp/Cargo.toml"
