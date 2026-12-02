#!/usr/bin/env bash
# Download EasyList and write the precompiled WKContentRuleList shipped with the app.
# A normal Xcode build does not run this. Commit the JSON it produces.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/Dormouse/Resources/Blocker/blocker.json"
TMP="$(mktemp)"
trap 'rm -f "$TMP"' EXIT

URL="${EASYLIST_URL:-https://easylist.to/easylist/easylist.txt}"
echo "→ Downloading EasyList"
curl -fsSL "$URL" -o "$TMP"

mkdir -p "$(dirname "$OUT")"
export PATH="${HOME}/.cargo/bin:/opt/homebrew/bin:/usr/local/bin:${PATH}"
if [[ -f "${HOME}/.cargo/env" ]]; then
  # shellcheck source=/dev/null
  source "${HOME}/.cargo/env"
fi

cargo run --release --manifest-path "$ROOT/rust/Cargo.toml" --bin compile_blocklist -- "$TMP" "$OUT"
echo "✓ $OUT"
