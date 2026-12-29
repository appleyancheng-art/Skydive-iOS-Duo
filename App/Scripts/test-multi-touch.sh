#!/bin/bash
# Exercise the production gesture player with a simulated clock.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/src"
cp Patches/{multi-touch,landscape}.rs "$tmp/src/"
cp Tests/MultiTouchWorker/worker.rs "$tmp/src/lib.rs"
cat > "$tmp/Cargo.toml" <<'EOF'
[package]
name = "multi-touch-check"
version = "0.1.0"
edition = "2024"
[dependencies]
tokio = { version = "1.53.1", features = ["sync", "rt", "time", "macros", "test-util"] }
EOF
cp .build/glide-pairing/Rust/Cargo.lock "$tmp/Cargo.lock"
cargo test --offline --manifest-path "$tmp/Cargo.toml"
