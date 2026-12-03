#!/usr/bin/env bash
# Download EasyList and EasyPrivacy and write the WKContentRuleList shipped with the app.
# A normal Xcode build does not run this. Commit the JSON it produces.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/Dormouse/Resources/Blocker/blocker.json"
TMP="$(mktemp)"
EASY="$(mktemp)"
PRIV="$(mktemp)"
trap 'rm -f "$TMP" "$EASY" "$PRIV"' EXIT

fetch() {
  local dest="$1"
  shift
  local url
  for url in "$@"; do
    echo "→ $url"
    if curl -fsSL --connect-timeout 15 --max-time 90 "$url" -o "$dest" && [[ -s "$dest" ]]; then
      return 0
    fi
    rm -f "$dest"
    echo "  failed, trying the next mirror" >&2
  done
  echo "error: could not download a filter list" >&2
  exit 1
}

echo "→ Downloading EasyList"
fetch "$EASY" \
  "${EASYLIST_URL:-https://easylist-downloads.adblockplus.org/easylist.txt}" \
  "https://easylist.to/easylist/easylist.txt"
echo "→ Downloading EasyPrivacy"
fetch "$PRIV" \
  "${EASYPRIVACY_URL:-https://easylist-downloads.adblockplus.org/easyprivacy.txt}" \
  "https://easylist.to/easylist/easyprivacy.txt"
cat "$EASY" "$PRIV" > "$TMP"

mkdir -p "$(dirname "$OUT")"
export PATH="${HOME}/.cargo/bin:/opt/homebrew/bin:/usr/local/bin:${PATH}"
if [[ -f "${HOME}/.cargo/env" ]]; then
  # shellcheck source=/dev/null
  source "${HOME}/.cargo/env"
fi

COMPILED="$(mktemp)"
trap 'rm -f "$TMP" "$EASY" "$PRIV" "$COMPILED"' EXIT
cargo run --release --manifest-path "$ROOT/rust/Cargo.toml" --bin compile_blocklist -- "$TMP" "$COMPILED"
python3 - "$COMPILED" <<'PY'
import json, sys
rules = json.load(open(sys.argv[1]))
if not isinstance(rules, list) or len(rules) < 1000:
    raise SystemExit(f"refusing to replace the blocklist ({len(rules) if isinstance(rules, list) else 'not a list'} rules)")
print(f"{len(rules)} rules")
PY
mv "$COMPILED" "$OUT"
echo "✓ $OUT"
