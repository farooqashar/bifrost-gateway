#!/usr/bin/env bash
# One-time setup on a fresh Oracle Cloud Ubuntu VM (Arm / Ampere A1 or x86).
# Installs Docker + Compose, creates .env with a setup token, and starts Bifrost.
# Usage: ./setup.sh
set -euo pipefail

cd "$(dirname "$0")"

# 1. Docker (official convenience script; includes the compose plugin)
if ! command -v docker >/dev/null 2>&1; then
  echo "==> Installing Docker"
  curl -fsSL https://get.docker.com | sudo sh
  sudo usermod -aG docker "$USER"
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
sudo docker compose ps
echo
echo "Bifrost is listening on 127.0.0.1:8080 on this VM (not public)."
echo "From your laptop:  ssh -L 8080:localhost:8080 ubuntu@<VM_PUBLIC_IP>"
echo "Then open:         http://localhost:8080"
