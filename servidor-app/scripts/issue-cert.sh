#!/usr/bin/env bash
# Emite o amplía el certificado único de APP (api, shop, cms, manager, studio, invoice, e-invoice, pay, payments, cobros, erp, cx, commerce). Todos deben apuntar ya al servidor en el DNS con HTTP-01 standalone.
# Nginx se detiene durante la emisión porque necesita el puerto 80.
# Usage: sudo bash issue-cert.sh your-domain.com ops@your-domain.com
set -euo pipefail
D="${1:?domain}"; MAIL="${2:?email}"
COMPOSE="/opt/stuvvion/docker-compose.yml"
apt-get install -y certbot >/dev/null
install -d /opt/stuvvion/acme
docker compose -f "$COMPOSE" stop nginx 2>/dev/null || true
certbot certonly --standalone --non-interactive --agree-tos -m "$MAIL" \
  --cert-name "$D" --expand \
  -d "api.$D" -d "shop.$D" -d "cms.$D" -d "manager.$D" -d "studio.$D" \
  -d "invoice.$D" -d "e-invoice.$D" -d "pay.$D" -d "payments.$D" -d "cobros.$D" -d "erp.$D" -d "cx.$D" -d "commerce.$D" \
  --pre-hook "docker compose -f $COMPOSE stop nginx" \
  --post-hook "docker compose -f $COMPOSE up -d nginx"
docker compose -f "$COMPOSE" up -d nginx
echo "Certificate issued. Renewal runs via certbot.timer with the same hooks."