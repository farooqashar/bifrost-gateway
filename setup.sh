#!/usr/bin/env bash
# Set up Bifrost on any Ubuntu/Debian VM (Oracle, GCP, Linode/Akamai, ...),
# Arm or x86. Safe to re-run: it skips steps that are already done.
# Installs Docker + Compose, creates .env with a setup token, renders
# config.json from the keys in .env, and starts Bifrost.
# Usage: ./setup.sh
set -euo pipefail

cd "$(dirname "$0")"

# 0. Small VMs (e.g. GCP e2-micro, 1 GB RAM): add 2 GB swap so Docker has room
mem_mb=$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)
if [ "$mem_mb" -lt 2000 ] && ! swapon --show | grep -q .; then
  echo "==> ${mem_mb} MB RAM detected; adding 2 GB swap"
  sudo fallocate -l 2G /swapfile
  sudo chmod 600 /swapfile
  sudo mkswap /swapfile >/dev/null
  sudo swapon /swapfile
  grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab >/dev/null
fi

# 1. Docker (official convenience script; includes the compose plugin)
if ! command -v docker >/dev/null 2>&1; then
  echo "==> Installing Docker"
  curl -fsSL https://get.docker.com | sudo sh
  sudo usermod -aG docker "$(id -un)"
  echo "==> Docker installed. You were added to the 'docker' group;"
  echo "    commands below use sudo, or log out and back in to drop it."
fi

# 2. .env with a random dashboard setup token
if [ ! -f .env ]; then
  echo "==> Creating .env"
  cp .env.example .env
  token="$(openssl rand -hex 32)"
  sed -i "s/^BIFROST_SETUP_TOKEN=.*/BIFROST_SETUP_TOKEN=${token}/" .env
  chmod 600 .env
  echo "==> Setup token (save it; you need it once to create the admin login):"
  echo "    ${token}"
fi

mkdir -p data
# Bifrost runs as UID 1000, GID 0 inside the container; the host user that
# owns data/ varies by image (ubuntu is 1001 on Oracle), so hand it over.
sudo chown -R 1000:0 data
sudo chmod -R u+rwX,g+rwX data

# 3. Build config.json from the keys in .env (only providers with keys are enabled)
if ! python3 render_config.py; then
  echo
  echo "!! Add at least one provider key to .env (nano .env), then re-run ./setup.sh"
  exit 0
fi

# 4. Start (recreate so a changed config.json is picked up)
echo "==> Starting Bifrost"
sudo docker compose pull
sudo docker compose up -d --force-recreate

# Wait until Bifrost reports healthy (or show why it didn't)
echo "==> Waiting for Bifrost to become healthy"
status=""
for _ in $(seq 1 30); do
  status="$(sudo docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' bifrost 2>/dev/null || true)"
  case "$status" in
    healthy|running) break ;;
  esac
  sleep 2
done
sudo docker compose ps
if [ "$status" != "healthy" ] && [ "$status" != "running" ]; then
  echo
  echo "!! Bifrost isn't healthy (status: ${status:-unknown}). Last log lines:"
  sudo docker compose logs --tail 20
  exit 1
fi
echo
echo "Bifrost is listening on 127.0.0.1:8080 on this VM (not public)."
echo "From your laptop:  ssh -N -L 8080:localhost:8080 <your-ssh-host-alias>"
echo "Then open:         http://localhost:8080"
echo "Smoke test here:   python3 test.py"
