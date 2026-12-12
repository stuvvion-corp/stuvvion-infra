#!/usr/bin/env bash
# STEP 1 of the migration to SSM (run ON THE SERVER as ubuntu, from /opt/stuvvion, while the classic .env is still a regular file).
# Copies the RAW value of every name in secrets.list from .env into one JSON object, uploads it to the private backups bucket with
# SSE (s3://<bucket>/tmp/secrets-to-ssm.json) and deletes the local copy. Prints names only, never values.
# STEP 2 runs on the Mac: ops/import-secrets-to-ssm.sh (puts each value in SSM and deletes every version of the S3 object).
set -euo pipefail
cd /opt/stuvvion
[ -f .env ] && [ ! -L .env ] || { echo ".env must be the classic regular file (it is a symlink or missing)" >&2; exit 2; }
BUCKET="$(grep -E '^BACKUP_BUCKET=' .env | cut -d= -f2-)"; : "${BUCKET:?BACKUP_BUCKET missing in .env}"
umask 077
TMP="$(mktemp)"; trap 'shred -u "$TMP" 2>/dev/null || rm -f "$TMP"' EXIT
python3 - "$TMP" <<'PY'
import json, sys
names = [l.strip() for l in open("secrets.list") if l.strip() and not l.lstrip().startswith("#")]
raw = {}
for line in open(".env"):
    if "=" in line and not line.lstrip().startswith("#"):
        k, v = line.rstrip("\n").split("=", 1)
        raw[k.strip()] = v
out = {n: raw[n] for n in names if raw.get(n, "") not in ("", '""', "''")}
json.dump(out, open(sys.argv[1], "w"))
print("exported:", " ".join(sorted(out)))
print("empty or absent (not exported, render-env will require them unless removed from secrets.list):", " ".join(n for n in names if n not in out) or "-")
PY
aws s3 cp "$TMP" "s3://${BUCKET}/tmp/secrets-to-ssm.json" --sse AES256 --only-show-errors --region us-east-1
echo "uploaded to s3://${BUCKET}/tmp/secrets-to-ssm.json. Now run ops/import-secrets-to-ssm.sh on the Mac."
