#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

# Restore tracked skill modes and keep all skill paths isolated from workers.
find skills -type d -exec chmod 755 {} +
while read -r mode _ _ path; do
  if [[ "$mode" == "100755" ]]; then
    chmod 755 "$path"
  else
    chmod 644 "$path"
  fi
done < <(git ls-files -s skills)

# Create the local Compose credentials once. Existing values are preserved across restarts.
if [[ ! -f .env ]]; then
  postgres_password="$(openssl rand -hex 24)"
  runner_token="$(openssl rand -hex 24)"
  cat > .env <<EOF
ARTEX_BIND_ADDR=0.0.0.0
POSTGRES_PASSWORD=$postgres_password
ARTEX_RUNNER_TOKEN=$runner_token
EOF
  chmod 600 .env
elif ! grep -q '^ARTEX_BIND_ADDR=' .env; then
  printf '\nARTEX_BIND_ADDR=0.0.0.0\n' >> .env
else
  sed -i 's/^ARTEX_BIND_ADDR=.*/ARTEX_BIND_ADDR=0.0.0.0/' .env
fi

# Keep the Compose project name stable so the server and runner share storage.
if ! grep -q '^COMPOSE_PROJECT_NAME=' .env; then
  printf '\nCOMPOSE_PROJECT_NAME=artex\n' >> .env
fi

# Wait for Docker-in-Docker to finish starting.
for _ in {1..30}; do
  if docker info >/dev/null 2>&1; then
    break
  fi
  sleep 1
done
docker info >/dev/null

# The server runs as root and refuses to start when its private data is owned by
# the Codespace user. Repair only the server-owned paths; leave executor-owned
# directories (exec-home, task workspaces) alone.
mkdir -p data/tasks data/egress-audit data/transcripts data/noa data/traffic/_index
sudo chown root:root data data/tasks data/egress-audit data/transcripts data/noa data/traffic data/traffic/_index
find data/transcripts data/noa data/traffic/_index -xdev -exec chown root:root {} +

# These build commands match the supported local checkout workflow. The two
# build-only images are required even though Compose does not start them.
docker compose build artex artex-runner
docker compose --profile build-only build artex-worker artex-egress-proxy
docker compose up -d
