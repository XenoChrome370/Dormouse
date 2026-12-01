#!/usr/bin/env bash
# Build dormouse_core for the active macOS arch and stage artifacts for Xcode.
# Xcode run-script phases use a minimal PATH — bootstrap cargo from rustup/Homebrew.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RUST_DIR="$ROOT/rust"
OUT_DIR="$ROOT/Dormouse/Bridging/Generated"

# Prefer an explicit cargo, then rustup shims, then Homebrew.
export PATH="${HOME}/.cargo/bin:/opt/homebrew/bin:/usr/local/bin:${PATH}"

if [[ -f "${HOME}/.cargo/env" ]]; then
  # shellcheck source=/dev/null
  source "${HOME}/.cargo/env"
fi

if ! command -v cargo >/dev/null 2>&1; then
  echo "error: cargo not found. Install Rust (https://rustup.rs) or ensure ~/.cargo/bin is available." >&2
  echo "  looked in: ${HOME}/.cargo/bin /opt/homebrew/bin /usr/local/bin" >&2
  exit 1
fi

# Keep cargo artifacts inside the repo unless the caller overrides.
TARGET_DIR="${CARGO_TARGET_DIR:-$RUST_DIR/target}"
export CARGO_TARGET_DIR="$TARGET_DIR"
mkdir -p "$OUT_DIR"

ARCH="$(uname -m)"
case "$ARCH" in
  arm64) RUST_TARGET="aarch64-apple-darwin" ;;
  x86_64) RUST_TARGET="x86_64-apple-darwin" ;;
  *) echo "Unsupported arch: $ARCH" >&2; exit 1 ;;
esac

# Match Xcode configuration when provided (Debug → debug, otherwise release).
PROFILE="${1:-}"
if [[ -z "$PROFILE" ]]; then
  case "${CONFIGURATION:-Release}" in
    Debug|debug) PROFILE="debug" ;;
    *) PROFILE="release" ;;
  esac
fi

echo "→ Building dormouse_core ($PROFILE) for $RUST_TARGET with $(command -v cargo)"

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
