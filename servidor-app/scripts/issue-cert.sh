#!/usr/bin/env bash
# Emite o amplía el certificado único de APP (api, shop, cms, manager, studio, invoice, e-invoice, pay, payments, erp, cx, store). Los que no tengan DNS se omiten; HTTP-01 standalone.
# Nginx se detiene durante la emisión porque necesita el puerto 80.
# Usage: sudo bash issue-cert.sh your-domain.com ops@your-domain.com
set -euo pipefail
D="${1:?domain}"; MAIL="${2:?email}"
COMPOSE="/opt/stuvvion/docker-compose.yml"
apt-get install -y certbot >/dev/null
install -d /opt/stuvvion/acme
docker compose -f "$COMPOSE" stop nginx 2>/dev/null || true
# Solo se piden los nombres que ya tienen DNS: uno sin registro haría fallar el certificado entero.
NAMES=()
for n in api shop cms manager studio invoice e-invoice pay payments erp cx store; do
  if getent ahostsv4 "$n.$D" >/dev/null; then NAMES+=(-d "$n.$D"); else echo "Sin DNS, se omite: $n.$D"; fi
done
[ "${#NAMES[@]}" -gt 0 ] || { echo "Ningún subdominio de $D tiene DNS" >&2; exit 1; }
certbot certonly --standalone --non-interactive --agree-tos -m "$MAIL" \
  --cert-name "$D" --expand --renew-with-new-domains "${NAMES[@]}" \
  --pre-hook "docker compose -f $COMPOSE stop nginx" \
  --post-hook "docker compose -f $COMPOSE up -d nginx"
docker compose -f "$COMPOSE" up -d nginx
echo "Certificate issued. Renewal runs via certbot.timer with the same hooks."