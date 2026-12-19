#!/usr/bin/env bash
set -euo pipefail

if [[ "$(id -u)" -ne 0 ]]; then
  echo "Run this script as root (sudo bash scripts/setup-vps.sh)" >&2
  exit 1
fi

apt-get update
apt-get install -y --no-install-recommends ca-certificates curl gnupg ufw

install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc

echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo "${VERSION_CODENAME}") stable" \
  > /etc/apt/sources.list.d/docker.list

apt-get update
apt-get install -y --no-install-recommends docker-ce docker-ce-cli containerd.io docker-compose-plugin
systemctl enable --now docker

ufw default deny incoming
ufw default allow outgoing
ufw allow OpenSSH
ufw allow 80/tcp
ufw allow 443/tcp
ufw allow 443/udp
ufw --force enable

mkdir -p /opt/speprove
chmod 750 /opt/speprove

echo "VPS bootstrap complete."
echo "Next steps:"
echo "  1. Clone speprove-infra into /opt/speprove"
echo "  2. Create .env, .env.be, .env.analyzer from *.example and run: chmod 600 .env .env.be .env.analyzer"
echo "  3. Log in to GHCR: echo <GHCR_PAT> | docker login ghcr.io -u <GITHUB_USER> --password-stdin"
echo "  4. Run: bash scripts/deploy.sh all"
