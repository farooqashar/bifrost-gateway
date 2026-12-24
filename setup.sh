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

# 2. .env, then fill in any missing generated secrets (never overwrites yours)
if [ ! -f .env ]; then
  echo "==> Creating .env"
  cp .env.example .env
fi
chmod 600 .env
set_if_blank() {  # set_if_blank VAR value: only fills VAR if it's empty or missing
  local var="$1" value="$2"
  if grep -q "^${var}=." .env; then return 1; fi
  if grep -q "^${var}=" .env; then
    sed -i "s|^${var}=.*|${var}=${value}|" .env
  else
    echo "${var}=${value}" >> .env
  fi
}
set_if_blank BIFROST_SETUP_TOKEN "$(openssl rand -hex 32)" || true
set_if_blank BIFROST_ADMIN_USERNAME "admin" || true
if set_if_blank BIFROST_ADMIN_PASSWORD "$(openssl rand -base64 18 | tr -d '/+=')"; then
  echo "==> Generated a dashboard password. See it with:  grep ADMIN .env"
fi
if set_if_blank BIFROST_VIRTUAL_KEY "sk-bf-$(openssl rand -hex 24)"; then
  echo "==> Generated a virtual key for apps. See it with: grep VIRTUAL_KEY .env"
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

# 3b. Public URL: run the Cloudflare Tunnel container only when a token is set.
# COMPOSE_PROFILES in .env makes plain `docker compose` commands include it too.
sed -i '/^COMPOSE_PROFILES=/d' .env
if grep -q '^CLOUDFLARE_TUNNEL_TOKEN=.' .env; then
  echo "COMPOSE_PROFILES=public" >> .env
  echo "==> Cloudflare Tunnel enabled (public URL)"
else
  sudo docker rm -f bifrost-cloudflared >/dev/null 2>&1 || true
fi

# 4. Start (recreate so a changed config.json is picked up)
echo "==> Starting Bifrost"
sudo docker compose pull
sudo docker compose up -d --force-recreate --remove-orphans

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
