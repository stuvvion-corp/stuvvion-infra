# Secretos fuera del disco: SSM Parameter Store

Estado: el flujo ya existe (`scripts/render-env.sh`, `scripts/export-secrets-for-ssm.sh`, `ops/import-secrets-to-ssm.sh`, `systemd/stuvvion-env.service`, `secrets.list`). Este documento lo ordena. La migración la ejecuta una persona; nada aquí se aplica solo.

## Cómo queda
- `/opt/stuvvion/config.env`: configuración no sensible (tags, URLs, banderas). En disco.
- SSM Parameter Store `/stuvvion/prod/<NOMBRE>` (SecureString): los nombres de `secrets.list`. Nunca en disco.
- `/run/stuvvion/env` (tmpfs, 0600): `config.env` + secretos, generado por `render-env.sh`. `/opt/stuvvion/.env` pasa a ser un enlace a él. Se borra al reiniciar y se regenera por la unidad `stuvvion-env`.
- Secretos de integraciones (Stripe, Nuvei, Resend, SMTP) pueden pasar después a la tabla cifrada de Management, rotables desde Manager (ver `management/docs/CREDENTIALS_AND_MAIL.md`).

## Requisito previo: permiso del nodo
El rol del nodo necesita leer `/stuvvion/prod/*` (política `ssm-secrets-read` en `infra-terraform/iam.tf`). Se aplica con `terraform apply` (autorización requerida).

## Migración (una sola vez)
1. [Mac] aplica Terraform con la política de lectura (`terraform plan` debe mostrar solo `aws_iam_role_policy.ssm_secrets_read` nuevo).
2. [Servidor] `sudo -iu ubuntu; cd /opt/stuvvion; cp .env .env.bak-$(date +%F)`; `./scripts/export-secrets-for-ssm.sh` (sube los valores a un objeto temporal en S3 y borra la copia local).
3. [Mac] `bash ops/import-secrets-to-ssm.sh` (los guarda en SSM y borra todas las versiones del objeto temporal).
4. [Mac] verifica solo nombres: `aws ssm get-parameters-by-path --path /stuvvion/prod/ --query 'Parameters[].Name' --region us-east-1`.
5. [Servidor] crea `config.env` con la parte no sensible del `.env` (copia el `.env` y quita las líneas de `secrets.list`), añade `SSM_PREFIX=/stuvvion/prod/`, instala la unidad: `sudo cp /opt/stuvvion/systemd/stuvvion-env.service /etc/systemd/system/ && sudo systemctl daemon-reload && sudo systemctl enable --now stuvvion-env`.
6. [Servidor] `./scripts/render-env.sh` debe imprimir `N secrets from SSM`. Después `docker compose up -d` y comprueba `docker compose ps`.
7. Solo con todo `healthy`: borra `.env.bak-*` con `shred -u`.

## Rotar un secreto
[Mac] `aws ssm put-parameter --name /stuvvion/prod/<NOMBRE> --type SecureString --overwrite --value file://<archivo 0600>`; [Servidor] `./scripts/render-env.sh && docker compose up -d <servicio>`.

## Reglas
- Un parámetro guarda el lado derecho crudo de la línea del `.env`, en una sola línea.
- Un secreto que falta en SSM solo se acepta como marcador vacío en `config.env`.
- Nunca pegues valores en chats ni en commits.
