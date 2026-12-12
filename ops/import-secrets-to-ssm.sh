#!/usr/bin/env bash
# STEP 2 of the migration to SSM (run ON THE MAC with your AWS admin profile, after servidor-app/scripts/export-secrets-for-ssm.sh).
# Downloads s3://<bucket>/tmp/secrets-to-ssm.json, stores every value as a SecureString in SSM under /stuvvion/prod/<NAME>
# (KMS key aws/ssm; --overwrite creates a new parameter version, kept in SSM history and CloudTrail), then deletes EVERY version
# of the S3 object (the bucket is versioned) and the local copy. Prints names only, never values.
#   bash ops/import-secrets-to-ssm.sh [bucket] [prefix]
set -euo pipefail
BUCKET="${1:-stuvvion-db-backups-prod}"; PREFIX="${2:-/stuvvion/prod/}"; KEY="tmp/secrets-to-ssm.json"; REGION=us-east-1
umask 077
TMP="$(mktemp)"; trap 'rm -P "$TMP" 2>/dev/null || shred -u "$TMP" 2>/dev/null || rm -f "$TMP"' EXIT
aws s3 cp "s3://${BUCKET}/${KEY}" "$TMP" --only-show-errors --region "$REGION"
python3 - "$TMP" "$PREFIX" "$REGION" <<'PY'
import json, subprocess, sys, tempfile, os
data = json.load(open(sys.argv[1])); prefix, region = sys.argv[2], sys.argv[3]
for name, value in sorted(data.items()):
    # The value goes through a 0600 temp file (file://), never through the command line or the shell history.
    with tempfile.NamedTemporaryFile("w", delete=False) as f:
        f.write(value); path = f.name
    try:
        subprocess.run(["aws", "ssm", "put-parameter", "--region", region, "--name", prefix + name, "--type", "SecureString",
                        "--overwrite", "--tier", "Standard", "--value", "file://" + path, "--output", "text", "--query", "Version"],
                       check=True, stdout=subprocess.DEVNULL)
        print("ok", prefix + name)
    finally:
        os.remove(path)
PY
# Delete every version and delete marker of the temporary object.
aws s3api list-object-versions --bucket "$BUCKET" --prefix "$KEY" --region "$REGION" --output json \
  | python3 -c 'import json,sys; d=json.load(sys.stdin); [print(v["VersionId"]) for v in d.get("Versions",[])+d.get("DeleteMarkers",[]) if v["Key"]==sys.argv[1]]' "$KEY" \
  | while read -r vid; do aws s3api delete-object --bucket "$BUCKET" --key "$KEY" --version-id "$vid" --region "$REGION" >/dev/null; done
echo "Done. s3://${BUCKET}/${KEY} deleted (all versions). Check: aws ssm get-parameters-by-path --path ${PREFIX} --query 'Parameters[].Name' --region ${REGION}"
