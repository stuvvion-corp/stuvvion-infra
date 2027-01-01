#!/usr/bin/env bash
# Pulls one tagged image from ECR and restarts that service with health gating.
# Usage: deploy.sh <management-api|commerce-api|einvoicing-api|einvoicing-web|stuvpayments-api|stuvpayments-web|stuvcommerce-web|stuverp-api|stuverp-web|cx-api|cx-web|graph-api|stuvgraph-app|manager-web> <tag>    (CI calls it through SSM)
set -euo pipefail
cd /opt/stuvvion
SVC="${1:?usage: deploy.sh <management-api|commerce-api|einvoicing-api|einvoicing-web|stuvpayments-api|stuvpayments-web|stuvcommerce-web|stuverp-api|stuverp-web|cx-api|cx-web|graph-api|stuvgraph-app|manager-web> <tag>}"; TAG="${2:?tag}"
case "$SVC" in
  management-api) VAR=MANAGEMENT_TAG;   EXTRA="";;
  commerce-api)   VAR=COMMERCE_TAG;     EXTRA="";;
  einvoicing-api) VAR=EINVOICING_TAG;   EXTRA="";;
  einvoicing-web) VAR=EINVOICING_WEB_TAG; EXTRA="";;
  stuvpayments-api) VAR=STUVPAY_TAG;    EXTRA="";;
  stuvpayments-web) VAR=STUVPAY_WEB_TAG; EXTRA="";;
  stuvcommerce-web) VAR=COMMERCE_WEB_TAG; EXTRA="";;
  stuverp-api)    VAR=ERP_TAG;          EXTRA="";;
  stuverp-web)    VAR=ERP_WEB_TAG;      EXTRA="";;
  cx-api)         VAR=CX_TAG;           EXTRA="";;
  cx-web)         VAR=CX_WEB_TAG;       EXTRA="";;
  graph-api)      VAR=GRAPH_TAG;        EXTRA="";;
  stuvgraph-app)  VAR=STUVGRAPH_APP_TAG; EXTRA="";;
  manager-web)    VAR=MANAGER_WEB_TAG;  EXTRA="";;
  *) echo "unknown service: $SVC"; exit 2;;
esac
# With secrets in SSM (config.env exists) the editable settings live in config.env and .env is rendered to tmpfs by render-env.sh.
# Without config.env (classic mode) everything stays in .env, exactly as before.
if [ -f config.env ]; then ENVFILE=config.env; else ENVFILE=.env; fi
render() { if [ "$ENVFILE" = config.env ]; then ./scripts/render-env.sh; fi; }
grep -q "^${VAR}=" "$ENVFILE" || { echo "${VAR} is missing in /opt/stuvvion/${ENVFILE}: add the line ${VAR}=${TAG} first" >&2; exit 2; }
sed -i "s/^${VAR}=.*/${VAR}=${TAG}/" "$ENVFILE"
render
# graph-api y stuvgraph-app viven en el perfil opcional `stuvgraph2`: tras su primer despliegue sano se añade a COMPOSE_PROFILES
# para que un `docker compose up -d` sin nombre y `--remove-orphans` lo traten como parte del stack.
enable_profile() {
  local prof
  case "$SVC" in graph-api|stuvgraph-app) prof=stuvgraph2;; einvoicing-api|einvoicing-web) prof=einvoicing;; stuvpayments-api) prof=stuvpayments;; stuvpayments-web) prof=stuvpayments-web;; stuvcommerce-web) prof=stuvcommerce-web;; stuverp-api|stuverp-web) prof=stuverp;; cx-api|cx-web) prof=stuvcx;; *) return 0;; esac
  grep -qE "^COMPOSE_PROFILES=.*${prof}" "$ENVFILE" && return 0
  if grep -qE '^COMPOSE_PROFILES=.+' "$ENVFILE"; then sed -i "s/^COMPOSE_PROFILES=\(.*\)/COMPOSE_PROFILES=\1,${prof}/" "$ENVFILE"
  elif grep -q '^COMPOSE_PROFILES=' "$ENVFILE"; then sed -i "s/^COMPOSE_PROFILES=.*/COMPOSE_PROFILES=${prof}/" "$ENVFILE"
  else echo "COMPOSE_PROFILES=${prof}" >> "$ENVFILE"; fi
  render
  echo "COMPOSE_PROFILES ahora incluye ${prof}"
}
# Nginx resuelve los upstreams fijos (management, commerce, manager-web) solo al cargar: un contenedor recreado cambia de IP
# y respondería 502 hasta recargar. La recarga no corta conexiones; si falla se avisa sin anular un despliegue ya sano.
reload_nginx() {
  docker compose exec -T nginx nginx -s reload || echo "AVISO: no se pudo recargar nginx; ejecuta: docker compose exec nginx nginx -s reload" >&2
}
set -a; . ./.env; set +a
aws ecr get-login-password --region us-east-1 | docker login --username AWS --password-stdin "${ECR_REGISTRY}"
docker compose pull "$SVC" $EXTRA
docker compose up -d --remove-orphans "$SVC" $EXTRA
for i in $(seq 1 30); do
  [ "$(docker inspect -f '{{.State.Health.Status}}' "$(docker compose ps -q "$SVC")")" = healthy ] && { enable_profile; reload_nginx; echo "deployed $SVC $TAG"; docker image prune -f >/dev/null; exit 0; }
  sleep 10
done
echo "$SVC did not become healthy; roll back with: deploy.sh $SVC <previous-tag>" >&2; exit 1