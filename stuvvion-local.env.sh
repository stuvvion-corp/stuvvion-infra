gen_sec() { openssl rand -base64 32 | tr -d '\n'; }

ADMIN_JWT_KEY_LINE=$(openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 2>/dev/null \
  | openssl pkcs8 -topk8 -nocrypt 2>/dev/null \
  | awk 'NF {sub(/\r/, ""); printf "%s\\n",$0}')

cat <<EOF > "$HOME/stuvvion-local.env"
# Copy to /opt/stuvvion/.env on the APP/single node (chmod 600). NEVER commit the real file.

COMPOSE_PROFILES=single-node
DB_HOST=postgres

ECR_REGISTRY=360992044542.dkr.ecr.us-east-1.amazonaws.com
MANAGEMENT_TAG=0.0.0
COMMERCE_TAG=0.0.0
CMS_TAG=0.0.0

DB_SUPERUSER_PASSWORD=$(gen_sec)
DB_MIGRATOR_PASSWORD=$(gen_sec)
DB_APP_PASSWORD=$(gen_sec)
DB_READONLY_PASSWORD=$(gen_sec)
COMMERCE_DB_APP_PASSWORD=$(gen_sec)
COMMERCE_DB_MIGRATOR_PASSWORD=$(gen_sec)
CMS_DB_PASSWORD=$(gen_sec)

REDIS_MGMT_PASSWORD=$(gen_sec)
REDIS_APPS_PASSWORD=$(gen_sec)
METRICS_PASSWORD=$(gen_sec)

CORS_ALLOWED_ORIGINS=https://manager.stuvvion.com,https://www.stuvvion.com
COMMERCE_CORS_ALLOWED_ORIGINS=https://shop.stuvvion.com
CMS_APP_URL=https://cms.stuvvion.com

ADMIN_JWT_PRIVATE_KEY="${ADMIN_JWT_KEY_LINE}"
ADMIN_MFA_ENCRYPTION_KEY=$(gen_sec)
ADMIN_APP_URL=https://manager.stuvvion.com
ADMIN_MAIL_FROM=no-reply@stuvvion.com
MANAGEMENT_SUPERADMIN_EMAIL=ops@stuvvion.com
SMTP_HOST=dummy-smtp.local
SMTP_PORT=587
SMTP_USERNAME=dummy-user
SMTP_PASSWORD=dummy-pass
MAIL_PROVIDER=disabled
RESEND_API_KEY=
CREDENTIALS_ENCRYPTION_KEY=$(gen_sec)
PAYMENTS_ENABLED=false
PAYMENTS_DEFAULT_PROVIDER=stub
PAYMENTS_SUCCESS_URL=https://manager.stuvvion.com/portal/billing?status=success
PAYMENTS_CANCEL_URL=https://manager.stuvvion.com/portal/billing?status=cancelled
STRIPE_ENABLED=false
STRIPE_SECRET_KEY=dummy-stripe-secret
STRIPE_WEBHOOK_SECRET=dummy-stripe-webhook
NUVEI_ENABLED=false
NUVEI_MERCHANT_ID=dummy-nuvei-merchant
NUVEI_MERCHANT_SITE_ID=dummy-nuvei-site
NUVEI_SECRET_KEY=dummy-nuvei-secret

MANAGEMENT_API_URL=https://api.stuvvion.com
MANAGEMENT_JWKS_URI=https://api.stuvvion.com/.well-known/jwks.json
MANAGEMENT_TOKEN_URL=https://api.stuvvion.com/oauth/token
MANAGEMENT_CLIENT_ID=stuvvion-stuvcommerce
MANAGEMENT_CLIENT_SECRET=$(gen_sec)
TENANT_JWT_ISSUER=https://api.stuvvion.com
PAYMENTS_GATEWAY=stub

CMS_APP_KEY=base64:$(openssl rand -base64 32 | tr -d '\n')

NODE_NAME=single
BACKUP_BUCKET=stuvvion-db-backups-prod
BACKUP_DATABASES="management stuvcommerce stuvgraph"
EOF
chmod 600 "$HOME/stuvvion-local.env"