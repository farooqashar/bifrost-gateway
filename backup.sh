#!/usr/bin/env bash
# Back up or restore everything a Bifrost server needs to move hosts:
# .env (API keys, setup token) and data/ (dashboard login, virtual keys,
# budgets, UI config, request logs). config.json is regenerated from .env.
#
#   ./backup.sh                      # writes bifrost-backup-YYYYmmdd-HHMM.tgz
#   ./backup.sh restore <file.tgz>   # on the new server, after git clone
#
# The archive contains secrets: keep it off GitHub and delete stray copies.
set -euo pipefail
cd "$(dirname "$0")"

compose() { sudo docker compose "$@"; }

if [ "${1:-}" = "restore" ]; then
  archive="${2:?usage: ./backup.sh restore <file.tgz>}"
  if [ -d data ] && [ -n "$(ls -A data 2>/dev/null)" ]; then
    echo "!! data/ already has content. Move it aside first: mv data data.old"
    exit 1
  fi
  tar -xzf "$archive"
  chmod 600 .env
  echo "==> Restored .env and data/. Now run ./setup.sh to install Docker (if needed) and start."
  exit 0
fi

[ -f .env ] || { echo "!! No .env here; nothing to back up."; exit 1; }
out="bifrost-backup-$(date +%Y%m%d-%H%M).tgz"

# Stop briefly so the SQLite databases are copied in a consistent state.
running=false
if command -v docker >/dev/null 2>&1 && [ -n "$(compose ps -q 2>/dev/null)" ]; then
  running=true
  echo "==> Stopping Bifrost for a consistent copy"
  compose stop
fi
sudo tar -czf "$out" .env data
sudo chown "$(id -un)" "$out"
chmod 600 "$out"
$running && compose start >/dev/null && echo "==> Bifrost restarted"

echo "==> Wrote $out"
echo "    Copy it to your laptop:  scp <this-host>:$(pwd)/$out ."
