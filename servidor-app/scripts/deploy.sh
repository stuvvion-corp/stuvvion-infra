#!/usr/bin/env bash
# Pulls one tagged image from ECR and restarts that service with health gating.
# Usage: deploy.sh <management-api|commerce-api|cms|graph-api|manager-web> <tag>    (CI calls it through SSM)
set -euo pipefail
cd /opt/stuvvion
SVC="${1:?usage: deploy.sh <management-api|commerce-api|cms|graph-api|manager-web> <tag>}"; TAG="${2:?tag}"
case "$SVC" in
  management-api) VAR=MANAGEMENT_TAG;   EXTRA="";;
  commerce-api)   VAR=COMMERCE_TAG;     EXTRA="";;
  cms)            VAR=CMS_TAG;          EXTRA="cms-queue cms-scheduler";;
  graph-api)      VAR=GRAPH_TAG;        EXTRA="";;
  manager-web)    VAR=MANAGER_WEB_TAG;  EXTRA="";;
  *) echo "unknown service: $SVC"; exit 2;;
esac
grep -q "^${VAR}=" .env || { echo "${VAR} is missing in /opt/stuvvion/.env: add the line ${VAR}=${TAG} first" >&2; exit 2; }
sed -i "s/^${VAR}=.*/${VAR}=${TAG}/" .env
set -a; . ./.env; set +a
aws ecr get-login-password --region us-east-1 | docker login --username AWS --password-stdin "${ECR_REGISTRY}"
docker compose pull "$SVC" $EXTRA
docker compose up -d --remove-orphans "$SVC" $EXTRA
for i in $(seq 1 30); do
  [ "$(docker inspect -f '{{.State.Health.Status}}' "$(docker compose ps -q "$SVC")")" = healthy ] && { echo "deployed $SVC $TAG"; docker image prune -f >/dev/null; exit 0; }
  sleep 10
done
echo "$SVC did not become healthy; roll back with: deploy.sh $SVC <previous-tag>" >&2; exit 1