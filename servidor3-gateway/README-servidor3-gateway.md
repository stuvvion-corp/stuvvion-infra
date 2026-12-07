# servidor3-gateway · Nodo 3 (us-west-2, t4g.micro, 1 GB)

Única entrada pública. Termina TLS (Let's Encrypt), enruta por host hacia los nodos 1 y 2 con certificado de origen fijado, sirve los front-ends estáticos (Manager web y sitio) y aloja Uptime Kuma (solo por SSM).

| Host | Destino |
|---|---|
| `api.<dominio>` | Nodo 1 · Management API (respaldo: nodo 2 con perfil `failover`) |
| `shop.<dominio>` | Nodo 2 · StuvCommerce |
| `cms.<dominio>` | Nodo 2 · StuvGraph CMS |
| `manager.<dominio>` | Estático `/opt/stuvvion/static/manager` (React) |
| `www.<dominio>` / `<dominio>` | Estático `/opt/stuvvion/static/website` (Nuxt) |

## Paso a paso

1. Terraform ya dejó la IP del nodo 3; crea los DNS (README-infra-terraform, paso 6) y espera la propagación.
2. SSM al nodo 3 (`--region us-west-2`). `sudo mkdir -p /opt/stuvvion/{config/origin-certs,static/manager,static/website,acme,data/uptime-kuma,scripts}`; copia `docker-compose.yml`, `config/nginx.conf` y `scripts/`; `.env` (solo `BACKUP_BUCKET`).
3. En `config/nginx.conf` reemplaza `your-domain.com` por tu dominio y `ORIGIN_NODE1_IP` / `ORIGIN_NODE2_IP` por las EIP de `terraform output`.
4. Certificados de origen: junta `node1.crt` y `node2.crt` (generados en cada origen) en `config/origin-certs/bundle.crt` (`cat node1.crt node2.crt > bundle.crt`).
5. **Primer arranque sin TLS público:** comenta temporalmente los 4 bloques `listen 443` (o arranca solo con el bloque :80), `docker compose up -d gateway`, luego `sudo bash scripts/issue-cert.sh <dominio> <correo>` y restaura los bloques 443; `docker compose up -d`.
6. Front-ends: se publican desde CI (`ci-cd/deploy-frontend.yml` → `scripts/deploy-static.sh`). Manual: `aws s3 sync dist s3://<bucket>/artifacts/manager/<rel>/` y luego `./scripts/deploy-static.sh manager <rel>`.
7. Uptime Kuma: `aws ssm start-session --target <id> --region us-west-2 --document-name AWS-StartPortForwardingSession --parameters '{"portNumber":["3001"],"localPortNumber":["3001"]}'` y abre `http://localhost:3001`. Monitores: `https://api.<dominio>/actuator/health` no está expuesto; usa `https://manager.<dominio>`, `https://shop.<dominio>/` y `https://cms.<dominio>/up`, más alerta por correo.

## Verificación

```bash
curl -sI https://api.<dominio>/ | head -1            # respuesta de la API (401/404 es válido: llega al origen)
curl -sI https://manager.<dominio>/ | head -1        # 200
docker compose logs --tail=50 gateway                # sin errores de upstream
```
Failover: detén `management-api` en el nodo 1 en una ventana de mantenimiento y confirma que `api.` responde desde el nodo 2 (solo si activaste el perfil `failover`).

## Notas

- Con 1 GB, el límite es 96 MB (Nginx) + 320 MB (Kuma). Si la memoria sube de 85 %, ver AUD-05.
- El CSP del Manager permite `connect-src` solo a `https://api.<dominio>`; ajústalo si cambias de dominio.
- Estado: escrito; no ejecutado.
