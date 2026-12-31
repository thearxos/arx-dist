#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
SYNC_SCRIPT="$SCRIPT_DIR/../community-db-sync.sh"
TMP="$(mktemp -d)"
trap 'rm -rf -- "$TMP"' EXIT

VALID="$TMP/valid.db"
cat > "$VALID" <<'EOF'
# arx public community registry test fixture
rekono|https://github.com/0xb0rn3/rekono-arx|tool|Native Arch and ArxOS packaging for Rekono|0xb0rn3|commit=bb96e5272486c261cf7878add451e34523774fff
EOF

bash "$SYNC_SCRIPT" --validate "$VALID"

expect_invalid() {
  local name="$1" file="$2"
  if bash "$SYNC_SCRIPT" --validate "$file" >/dev/null 2>&1; then
    printf 'FAIL: accepted invalid fixture: %s\n' "$name" >&2
    exit 1
  fi
  printf 'PASS: rejected %s\n' "$name"
}

cp "$VALID" "$TMP/short-pin.db"
sed -i 's/commit=bb96e5272486c261cf7878add451e34523774fff/commit=bb96e5272486c261cf7878add451e34523774fff0/' "$TMP/short-pin.db"
expect_invalid "41-character source pin" "$TMP/short-pin.db"

sed 's/|tool|/|unknown|/' "$VALID" > "$TMP/category.db"
expect_invalid "unsupported category" "$TMP/category.db"

sed 's#https://github.com/#http://github.com/#' "$VALID" > "$TMP/http.db"
expect_invalid "non-HTTPS repository URL" "$TMP/http.db"

cat "$VALID" "$VALID" > "$TMP/duplicate.db"
expect_invalid "duplicate package name" "$TMP/duplicate.db"

sed 's/$/|unexpected/' "$VALID" > "$TMP/extra-field.db"
expect_invalid "extra database field" "$TMP/extra-field.db"

head -c 4194305 /dev/zero > "$TMP/oversized.db"
expect_invalid "catalog larger than 4 MiB" "$TMP/oversized.db"

printf '\nAll community catalog validation tests passed.\n'
