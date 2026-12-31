#!/usr/bin/env bash
# Install the signed-off Arx community catalog refresh helper on an existing host.
set -Eeuo pipefail

readonly ASSET_REVISION="dd59af868cbe14dcbead62ee53337dec809d4177"
readonly RAW_BASE="https://raw.githubusercontent.com/0xb0rn3/arx-dist/${ASSET_REVISION}"

[[ "$EUID" -eq 0 ]] || { echo "Run with sudo: install-community-db-sync.sh" >&2; exit 1; }
command -v curl >/dev/null 2>&1 || { echo "curl is required" >&2; exit 1; }
command -v systemctl >/dev/null 2>&1 || { echo "systemd is required on ArxOS" >&2; exit 1; }

tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT

fetch() {
  local path="$1" output="$2"
  curl --fail --silent --show-error --location --retry 4 --retry-all-errors --retry-delay 2 --connect-timeout 15 --max-time 60 "${RAW_BASE}/${path}" --output "$output"
}

fetch community-db-sync.sh "$tmp/community-db-sync.sh"
fetch systemd/arx-community-db-sync.service "$tmp/arx-community-db-sync.service"
fetch systemd/arx-community-db-sync.timer "$tmp/arx-community-db-sync.timer"
bash -n "$tmp/community-db-sync.sh"

install -d -o root -g root -m 0755 /usr/local/libexec /usr/share/arxos /usr/lib/systemd/system
install -o root -g root -m 0755 "$tmp/community-db-sync.sh" /usr/local/libexec/arx-community-db-sync
install -o root -g root -m 0644 "$tmp/arx-community-db-sync.service" /usr/lib/systemd/system/arx-community-db-sync.service
install -o root -g root -m 0644 "$tmp/arx-community-db-sync.timer" /usr/lib/systemd/system/arx-community-db-sync.timer

systemctl daemon-reload
if ! systemctl enable arx-community-db-sync.timer; then
  echo "[arx] warning: could not enable the community catalog timer in this environment" >&2
fi

# Refresh immediately. A network failure leaves the old catalog untouched; the
# enabled timer retries on boot and daily, so installation itself is not rolled back.
if systemctl start arx-community-db-sync.service; then
  echo "[arx] community catalog refreshed or already current"
else
  echo "[arx] warning: immediate catalog refresh failed; existing snapshot preserved and timer will retry" >&2
fi

systemctl start arx-community-db-sync.timer || {
  echo "[arx] warning: timer could not be started in this environment; enable it with systemctl start arx-community-db-sync.timer" >&2
}

echo "[arx] community catalog auto-refresh installed"
