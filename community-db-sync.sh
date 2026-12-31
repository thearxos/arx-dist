#!/usr/bin/env bash
# Refresh the packaged Arx community registry without replacing a good snapshot
# with an empty, malformed, oversized, or partially downloaded file.
set -Eeuo pipefail

readonly CATALOG_URL="https://raw.githubusercontent.com/thearxos/arx-pub-db/main/community.db"
readonly CATALOG_PATH="${ARXOS_COMMUNITY_DB_PATH:-/usr/share/arxos/community.db}"
readonly MAX_BYTES=4194304

log() { printf '[arx-community-db] %s\n' "$*"; }
die() { log "ERROR: $*" >&2; exit 1; }

validate_catalog() {
  local file="$1"
  [[ -f "$file" && -s "$file" ]] || die "catalog is missing or empty"
  local bytes
  bytes="$(wc -c < "$file")"
  (( bytes <= MAX_BYTES )) || die "catalog exceeds the 4 MiB limit"
  iconv -f UTF-8 -t UTF-8 "$file" >/dev/null 2>&1 || die "catalog is not valid UTF-8"

  awk -F'|' '
    /^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
    {
      if (NF != 6) {
        printf "invalid catalog row %d: expected exactly six fields\n", NR > "/dev/stderr"
        bad = 1; exit 1
      }
      for (i = 1; i <= 6; i++) {
        if ($i == "" || $i ~ /^[[:space:]]*$/) {
          printf "invalid catalog row %d: empty field\n", NR > "/dev/stderr"
          bad = 1; exit 1
        }
      }
      if ($1 !~ /^[a-z0-9-]+$/) {
        printf "invalid catalog row %d: invalid package name\n", NR > "/dev/stderr"
        bad = 1; exit 1
      }
      if ($2 !~ /^https:\/\/[A-Za-z0-9.-]+\/[^[:space:]]+$/) {
        printf "invalid catalog row %d: repository URL must be HTTPS\n", NR > "/dev/stderr"
        bad = 1; exit 1
      }
      if ($3 !~ /^(tool|theme|plugin|arsenal|kernel|lib|other)$/) {
        printf "invalid catalog row %d: unsupported category\n", NR > "/dev/stderr"
        bad = 1; exit 1
      }
      if ($5 !~ /^[A-Za-z0-9-]+$/) {
        printf "invalid catalog row %d: invalid maintainer handle\n", NR > "/dev/stderr"
        bad = 1; exit 1
      }
      pin = substr($6, 8)
      if (substr($6, 1, 7) != "commit=" || length(pin) != 40 || pin !~ /^[0-9a-f]+$/) {
        printf "invalid catalog row %d: source pin must be commit=<40 lowercase hex>\n", NR > "/dev/stderr"
        bad = 1; exit 1
      }
      if (seen[$1]++) {
        printf "invalid catalog row %d: duplicate package name %s\n", NR, $1 > "/dev/stderr"
        bad = 1; exit 1
      }
      rows++
    }
    END {
      if (!bad && rows == 0) {
        print "invalid catalog: no entries found" > "/dev/stderr"
        exit 1
      }
    }
  ' "$file" || die "catalog validation failed"
}

case "${1:-}" in
  --validate)
    [[ $# -eq 2 ]] || die "usage: $0 --validate FILE"
    validate_catalog "$2"
    log "catalog format is valid"
    exit 0
    ;;
  --help|-h)
    printf 'Usage: %s [--validate FILE]\n' "$0"
    printf 'Without arguments, fetch and atomically refresh %s\n' "$CATALOG_PATH"
    exit 0
    ;;
  "")
    ;;
  *)
    die "unknown option: $1"
    ;;
esac

[[ "$EUID" -eq 0 ]] || die "run as root"
command -v curl >/dev/null 2>&1 || die "curl is required"
command -v iconv >/dev/null 2>&1 || die "iconv is required"

dest_dir="$(dirname "$CATALOG_PATH")"
install -d -o root -g root -m 0755 "$dest_dir"
tmp="$(mktemp "$dest_dir/.community.db.XXXXXX")"
trap 'rm -f -- "$tmp"' EXIT

log "fetching current community registry"
curl --fail --silent --show-error --location --connect-timeout 15 --max-time 60 --max-filesize "$MAX_BYTES" --retry 4 --retry-all-errors --retry-delay 2 "$CATALOG_URL" --output "$tmp" || die "download failed; existing catalog was not changed"

validate_catalog "$tmp"

if [[ -f "$CATALOG_PATH" ]] && cmp -s "$tmp" "$CATALOG_PATH"; then
  log "catalog is already current"
  exit 0
fi

# Install to a temporary sibling, then rename on the same filesystem so readers
# see either the old complete catalog or the new complete catalog, never a partial file.
next="$dest_dir/.community.db.next.$$"
trap 'rm -f -- "$tmp" "$next"' EXIT
install -o root -g root -m 0644 "$tmp" "$next"
mv -f -- "$next" "$CATALOG_PATH"
log "community registry refreshed successfully"
