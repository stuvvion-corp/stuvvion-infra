# App web del comerciante de StuvCommerce (commerce.<dominio>)

Es la app de `stuvvion-corp/stuvcommerceapp` compilada para navegador. La API sigue en `shop.<dominio>`.

## Una sola vez
1. DNS (IONOS): registro `A` `commerce` con la IP del servidor APP.
2. Certificado: `sudo bash issue-cert.sh <dominio> <correo>` (amplía el certificado único; detiene Nginx un momento).
3. ECR: `terraform plan` y, revisado el plan, `terraform apply` (crea `stuvvion/stuvcommerce-web`). Para publicar con GitHub Actions, añadir además `stuvvion-corp/stuvcommerceapp` con su ID a `github_repositories` y definir en el repositorio las variables `APP_INSTANCE_ID` y `AWS_DEPLOY_ROLE_ARN`.
4. En el servidor, copiar `docker-compose.yml`, `config/nginx.conf` y `scripts/deploy.sh`.
5. En el `.env` del servidor (o `config.env`):
   - `COMMERCE_WEB_TAG=0.0.0` (`deploy.sh` exige que la línea exista).
   - Añadir `https://commerce.<dominio>` a `CORS_ALLOWED_ORIGINS` y a `COMMERCE_CORS_ALLOWED_ORIGINS`.
   - `TENANT_LAUNCH_STUVCOMMERCE_URL=https://commerce.<dominio>/`
6. `docker compose up -d management-api commerce-api`.

## Publicar una versión
Etiqueta `vX.Y.Z` en `stuvcommerceapp`, o desde tu Mac: `ops/release.sh stuvcommerce-web X.Y.Z`. Después, `docker compose exec nginx nginx -s reload` (lo hace `deploy.sh`).

## Comprobar
- `https://commerce.<dominio>/healthz` responde `ok`.
- Iniciar sesión, ver productos y pedidos, y crear un producto. Si el inicio de sesión falla con error de red, revisar los dos CORS.

## Volver atrás
`/opt/stuvvion/scripts/deploy.sh stuvcommerce-web <versión-anterior>`.

## Antes de vender
- `PAYMENTS_GATEWAY` de `commerce-api` **no puede quedar en `sandbox`**: esa pasarela es simulada y da por pagado cualquier pedido enviado con `tok_ok`. En producción: `nuvei` (requiere `PAYMENTS_CREDENTIALS_KEY`) o `stuvpayments` cuando esté publicado.
