#!/usr/bin/env bash
# Build dormouse_core for the active macOS arch and stage artifacts for Xcode.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RUST_DIR="$ROOT/rust"
OUT_DIR="$ROOT/Dormouse/Bridging/Generated"
TARGET_DIR="${CARGO_TARGET_DIR:-$RUST_DIR/target}"

mkdir -p "$OUT_DIR"

ARCH="$(uname -m)"
case "$ARCH" in
  arm64) RUST_TARGET="aarch64-apple-darwin" ;;
  x86_64) RUST_TARGET="x86_64-apple-darwin" ;;
  *) echo "Unsupported arch: $ARCH" >&2; exit 1 ;;
esac

PROFILE="${1:-release}"
echo "→ Building dormouse_core ($PROFILE) for $RUST_TARGET"

cd "$RUST_DIR"
if [[ "$PROFILE" == "debug" ]]; then
  cargo build --target "$RUST_TARGET"
  LIB="$TARGET_DIR/$RUST_TARGET/debug/libdormouse_core.a"
else
  cargo build --release --target "$RUST_TARGET"
  LIB="$TARGET_DIR/$RUST_TARGET/release/libdormouse_core.a"
fi

cp "$LIB" "$OUT_DIR/libdormouse_core.a"
cp "$RUST_DIR/include/dormouse_core.h" "$OUT_DIR/dormouse_core.h"

echo "✓ Staged $OUT_DIR/libdormouse_core.a"
echo "✓ Staged $OUT_DIR/dormouse_core.h"
