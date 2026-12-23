# StuvCommerce: factura electrónica de cada pedido

Cada pedido pagado de un comercio se factura con su propio emisor en `einvoicing`. Apagada por defecto.

## Requisitos
`einvoicing-api` desplegado y probado ([EINVOICING-DESPLIEGUE.md](EINVOICING-DESPLIEGUE.md)), Management con `POST /api/v1/service/organization-tokens` y la versión de `stuvcommerce` que incluye la migración V7.

## Activar
1. En Management, como `platform-admin`, crear la cuenta de servicio `stuvvion-stuvcommerce-invoicing` con **solo** el scope `organization-tokens:issue` (`docs/SERVICE_ACCOUNTS.md`). El secreto se muestra una vez.
   Ese permiso deja actuar en Facturación en nombre de cualquier organización: trátalo como una contraseña y rótalo cada 90 días.
2. En el `.env` del servidor:
   ```bash
   echo "COMMERCE_INVOICING_URL=http://einvoicing-api:8080" >> .env
   echo "COMMERCE_INVOICING_CLIENT_ID=stuvvion-stuvcommerce-invoicing" >> .env
   read -rs V; echo "COMMERCE_INVOICING_CLIENT_SECRET=$V" >> .env; unset V
   ```
   Si usas SSM, guarda el secreto allí y añade `COMMERCE_INVOICING_CLIENT_SECRET` a `secrets.list` **después** de crearlo.
3. `docker compose up -d commerce-api`.

## Cada comercio
Contrata Facturación, carga su firma y su punto de emisión, y lo activa en la app de StuvCommerce, en **Tiendas › Factura electrónica**. Conviene empezar con un emisor en ambiente de pruebas del SRI.

## Apagar
Vaciar `COMMERCE_INVOICING_URL` y repetir el paso 3. Las facturas en cola quedan sin enviar.
