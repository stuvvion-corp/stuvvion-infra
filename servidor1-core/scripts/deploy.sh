#!/usr/bin/env bash
# Pulls the tagged image from ECR and restarts the stack with health gating. Usage: deploy.sh <tag>  (CI calls this through SSM)
set -euo pipefail
cd /opt/stuvvion
TAG="${1:?usage: deploy.sh <tag>}"
sed -i "s/^MANAGEMENT_TAG=.*/MANAGEMENT_TAG=${TAG}/" .env
set -a; . ./.env; set +a
aws ecr get-login-password --region us-east-1 | docker login --username AWS --password-stdin "${ECR_REGISTRY}"
docker compose pull management-api
docker compose up -d --remove-orphans
for i in $(seq 1 30); do
  [ "$(docker inspect -f '{{.State.Health.Status}}' "$(docker compose ps -q management-api)")" = healthy ] && { echo "deployed ${TAG}"; docker image prune -f >/dev/null; exit 0; }
  sleep 10
done
echo "management-api did not become healthy; rolling back is: deploy.sh <previous-tag>" >&2; exit 1
