#!/usr/bin/env bash
# Issues/renews one wildcard-free multi-SAN Let's Encrypt cert (HTTP-01 through the running gateway). Usage: sudo bash issue-cert.sh your-domain.com ops@your-domain.com
set -euo pipefail
D="${1:?domain}"; MAIL="${2:?email}"
apt-get install -y certbot >/dev/null
install -d /opt/stuvvion/acme
certbot certonly --webroot -w /opt/stuvvion/acme --non-interactive --agree-tos -m "$MAIL" \
  -d "$D" -d "www.$D" -d "api.$D" -d "manager.$D" -d "shop.$D" -d "cms.$D" \
  --deploy-hook "docker exec stuvvion-gateway-gateway-1 nginx -s reload"
echo "renewal is automatic (certbot.timer). Check: systemctl list-timers | grep certbot"
