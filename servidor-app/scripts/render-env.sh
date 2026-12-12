#!/usr/bin/env bash
# Builds the environment for docker compose WITHOUT secrets on disk:
#   /opt/stuvvion/config.env   non-sensitive settings (tags, URLs, flags)          -> on disk
#   SSM Parameter Store        secrets listed in secrets.list, SecureString (KMS)  -> never on disk
#   /run/stuvvion/env          config.env + secrets, 0600, tmpfs (gone on reboot)  <- /opt/stuvvion/.env is a symlink to it
# Legacy mode: if config.env does not exist, nothing is done and the classic .env keeps working.
# Run as ubuntu (deploy.sh and the stuvvion-env systemd unit call it). Never prints values.
set -euo pipefail
APP_DIR="${STUVVION_DIR:-/opt/stuvvion}"
CONFIG="$APP_DIR/config.env"
LIST="$APP_DIR/secrets.list"
OUT_DIR="${STUVVION_RUN_DIR:-/run/stuvvion}"
OUT="$OUT_DIR/env"
REGION="${AWS_REGION:-us-east-1}"

[ -f "$CONFIG" ] || { echo "render-env: $CONFIG not found: legacy .env mode, nothing to do"; exit 0; }
[ -f "$LIST" ] || { echo "render-env: $LIST not found" >&2; exit 2; }
PREFIX="$(grep -E '^SSM_PREFIX=' "$CONFIG" | tail -1 | cut -d= -f2- || true)"; PREFIX="${PREFIX:-/stuvvion/prod/}"

mapfile -t NAMES < <(grep -vE '^\s*(#|$)' "$LIST" | sed 's/[[:space:]]//g' | sort -u)
mkdir -p "$OUT_DIR" 2>/dev/null && chmod 700 "$OUT_DIR" || { echo "render-env: no puedo crear $OUT_DIR; instala y arranca la unidad: sudo systemctl enable --now stuvvion-env" >&2; exit 4; }
umask 077
TMP="$(mktemp "$OUT_DIR/.env.XXXXXX")"

SECRETS="$(mktemp "$OUT_DIR/.sec.XXXXXX")"
trap 'rm -f "$TMP" "$SECRETS"' EXIT

# 1) Secrets, 10 per call (API limit).
missing=()
for ((i = 0; i < ${#NAMES[@]}; i += 10)); do
  batch=("${NAMES[@]:i:10}")
  params=(); for n in "${batch[@]}"; do params+=("${PREFIX}${n}"); done
  json="$(aws ssm get-parameters --region "$REGION" --with-decryption --names "${params[@]}" --output json)"
  while IFS= read -r n; do missing+=("${n#"$PREFIX"}"); done < <(printf '%s' "$json" | python3 -c 'import json,sys; [print(x) for x in json.load(sys.stdin)["InvalidParameters"]]')
  # Each parameter holds the RAW right-hand side of the old .env line (quotes included), so compose and bash read it exactly as before.
  printf '%s' "$json" | PREFIX="$PREFIX" python3 -c '
import json, os, sys
p = os.environ["PREFIX"]
for x in json.load(sys.stdin)["Parameters"]:
    v = x["Value"]
    if "\n" in v: sys.exit("render-env: " + x["Name"] + " contains a newline; store it on one line")
    print(x["Name"][len(p):] + "=" + v)
' >> "$SECRETS"
done

# 2) A secret that is not in SSM is only allowed as an EMPTY placeholder in config.env (e.g. unused Stripe keys).
#    A non-empty secret in config.env is refused: secrets must not live on disk.
for n in "${missing[@]}"; do
  if ! grep -qE "^${n}=(''|\"\")?$" "$CONFIG"; then
    echo "render-env: $n is not in SSM (${PREFIX}$n) and config.env does not have it as an empty placeholder" >&2; exit 3
  fi
done
present="$(cut -d= -f1 "$SECRETS" | paste -sd'|' -)"
for n in "${NAMES[@]}"; do
  if grep -qE "^${n}=.+" "$CONFIG" && ! grep -qE "^${n}=(''|\"\")$" "$CONFIG"; then
    echo "render-env: WARNING $n has a value in config.env; the SSM value is used. Remove it from config.env." >&2
  fi
done

# 3) config.env without the names that come from SSM (SSM always wins), then the secrets.
if [ -n "$present" ]; then grep -vE "^(${present})=" "$CONFIG" > "$TMP" || true; else cat "$CONFIG" > "$TMP"; fi
printf '\n# --- secrets from SSM %s (rendered %s) ---\n' "$PREFIX" "$(date -u +%FT%TZ)" >> "$TMP"
cat "$SECRETS" >> "$TMP"

COUNT="$(grep -c '' "$SECRETS" || true)"
mv -f "$TMP" "$OUT"; rm -f "$SECRETS"; trap - EXIT
ln -sfn "$OUT" "$APP_DIR/.env"
echo "render-env: ${COUNT} secrets from SSM, ${#missing[@]} empty placeholders -> $OUT (tmpfs); $APP_DIR/.env -> $OUT"
