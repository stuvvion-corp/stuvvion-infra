# Levantar todo en el servidor y retirar el CMS Laravel

Ya funcionan: Management, Manager, StuvCommerce (API), Facturación (API y web) y StuvGraph (API y Studio).
Faltan: **StuvERP**, **StuvPayments** y **retirar el CMS Laravel**. Sigue el orden; si un paso falla, no sigas.

Como al final se copia el `nginx.conf` completo (que ya permite los formularios de Nuvei), **no hace falta** el cambio de una sola línea de la publicación de Nuvei.

**Antes de empezar:** fusiona el PR 46 de `stuverp` (exige tener el ERP contratado) junto con los demás. No publiques StuvERP sin él.

## 1. IONOS
Registros A `pay`, `payments` y `erp` → IP del servidor. Comprueba con `dig +short erp.stuvvion.com` (y los otros dos).

## 2. Mac: Terraform, archivos y repositorios
```bash
cd stuvvion-infra && git checkout main && git pull
cd infra-terraform && terraform plan   # crear stuverp-web (y stuverp-api / stuvpayments-api si faltan); nada se destruye
terraform apply && cd ..
aws s3 sync servidor-app/ s3://stuvvion-db-backups-prod/bootstrap/servidor-app/ --delete --exclude "*.env" --region us-east-1
for r in stuvpayments-api stuverp stuverp-app; do [ -d ../$r ] || git clone https://github.com/stuvvion-corp/$r ../$r; done
```

## 3. Servidor: secretos, variables y bases de datos
Haz los pasos 3 y 4 de `STUVPAYMENTS-DESPLIEGUE.md` y los pasos 4b, 3 y 4 de `STUVERP-DESPLIEGUE.md` (4b primero: de ahí sale un secreto). No copies todavía ningún archivo.

## 4. Servidor: respaldo e importación del CMS antiguo
Pasos 1 y 2 de `RETIRO-CMS-LARAVEL.md`. La importación debe terminar con código `0`; con `3` revisa `warnings` antes de seguir.
Comprueba en Studio que el contenido está en el equipo correcto.

## 5. Servidor: archivos nuevos, certificado y Nginx
```bash
cd /opt/stuvvion
cp docker-compose.yml docker-compose.yml.antes; cp config/nginx.conf config/nginx.conf.antes
aws s3 cp --recursive s3://stuvvion-db-backups-prod/bootstrap/servidor-app/ /opt/stuvvion/ --exclude '*.env' --region us-east-1
sed -i "s/your-domain\.com/stuvvion.com/g" config/nginx.conf && chmod 750 scripts/*.sh
diff docker-compose.yml.antes docker-compose.yml; diff config/nginx.conf.antes config/nginx.conf   # revisa que no se pierda un cambio tuyo
if [ -f config.env ]; then ./scripts/render-env.sh; fi
docker compose config -q && sudo bash scripts/issue-cert.sh stuvvion.com <correo>
docker compose up -d --no-deps --force-recreate nginx management-api
docker compose exec nginx nginx -t && docker compose exec nginx nginx -s reload
```
Hay un corte de uno o dos minutos (Nginx mientras se emite el certificado y Management al reiniciar).

## 6. Mac: publicar
1. Management y Manager seguidos (cobros con Nuvei), con tu función `release`: `release management v1.0.25 && release manager v1.0.35`.
2. El resto:
```bash
cd stuvvion-infra
ops/release.sh stuvpayments-api 1.0.0
ops/release.sh stuverp-api 1.0.1
ops/release.sh stuverp-web 1.0.0
```

## 7. Comprobar
Paso 4 de `RETIRO-CMS-LARAVEL.md`, paso 7 de `STUVPAYMENTS-DESPLIEGUE.md` y paso 6 de `STUVERP-DESPLIEGUE.md`.

## 8. Servidor: detener Laravel
Solo si todo lo anterior salió bien: paso 5 de `RETIRO-CMS-LARAVEL.md`. No borra datos y se puede volver atrás.
