#!/usr/bin/env bash
# Issues ONE multi-SAN Let's Encrypt certificate with standalone HTTP-01, then starts Nginx.
# Nginx must be stopped during issuance because port 80 is needed. The renewal keeps the same stop/start hooks.
# Usage: sudo bash issue-cert.sh your-domain.com ops@your-domain.com
set -euo pipefail
D="${1:?domain}"; MAIL="${2:?email}"
COMPOSE="/opt/stuvvion/docker-compose.yml"
apt-get install -y certbot >/dev/null
install -d /opt/stuvvion/acme
docker compose -f "$COMPOSE" stop nginx 2>/dev/null || true
certbot certonly --standalone --non-interactive --agree-tos -m "$MAIL" \
  -d "$D" -d "www.$D" -d "api.$D" -d "manager.$D" -d "shop.$D" -d "cms.$D" \
  --pre-hook "docker compose -f $COMPOSE stop nginx" \
  --post-hook "docker compose -f $COMPOSE up -d nginx"
docker compose -f "$COMPOSE" up -d nginx
echo "Certificate issued. Renewal runs via certbot.timer with the same hooks. Check: systemctl list-timers | grep certbot"
