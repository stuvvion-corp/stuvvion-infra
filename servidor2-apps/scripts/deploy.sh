#!/usr/bin/env bash
# Usage: deploy.sh <commerce|cms> <tag>   (CI calls it through SSM)
set -euo pipefail
cd /opt/stuvvion
APP="${1:?usage: deploy.sh commerce|cms <tag>}"; TAG="${2:?tag}"
case "$APP" in commerce) VAR=COMMERCE_TAG; SVC=commerce-api;; cms) VAR=CMS_TAG; SVC=cms;; *) echo "unknown app"; exit 2;; esac
sed -i "s/^${VAR}=.*/${VAR}=${TAG}/" .env
set -a; . ./.env; set +a
aws ecr get-login-password --region us-east-1 | docker login --username AWS --password-stdin "${ECR_REGISTRY}"
docker compose pull "$SVC" $( [ "$APP" = cms ] && echo cms-queue )
docker compose up -d --remove-orphans
for i in $(seq 1 30); do
  [ "$(docker inspect -f '{{.State.Health.Status}}' "$(docker compose ps -q "$SVC")")" = healthy ] && { echo "deployed $APP $TAG"; docker image prune -f >/dev/null; exit 0; }
  sleep 10
done
echo "$SVC unhealthy; roll back with: deploy.sh $APP <previous-tag>" >&2; exit 1
