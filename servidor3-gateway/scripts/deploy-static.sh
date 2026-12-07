#!/usr/bin/env bash
# Syncs a front-end build from S3 into the gateway. Usage: deploy-static.sh <manager|website> <release-id>   (CI calls it through SSM)
set -euo pipefail
SITE="${1:?manager|website}"; REL="${2:?release id}"
set -a; . /opt/stuvvion/.env; set +a
DEST="/opt/stuvvion/static/${SITE}"
install -d "${DEST}.new"
aws s3 sync "s3://${BACKUP_BUCKET}/artifacts/${SITE}/${REL}/" "${DEST}.new/" --delete --region us-east-1 --only-show-errors
[ -f "${DEST}.new/index.html" ] || { echo "build has no index.html"; rm -rf "${DEST}.new"; exit 1; }
[ -d "$DEST" ] && mv "$DEST" "${DEST}.prev"
mv "${DEST}.new" "$DEST"; rm -rf "${DEST}.prev"
echo "static ${SITE} -> ${REL}"
