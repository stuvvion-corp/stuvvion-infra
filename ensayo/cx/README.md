# Ensayo del despliegue de CX

`ensayar.sh` levanta en tu equipo lo mismo que irá al servidor (`servidor-app/`: compose, Nginx, scripts) con PostgreSQL nuevo, HTTPS propio y las imágenes que le digas, y comprueba:

1. La base y la carpeta de datos se crean con `cx-db.sh`.
2. El proxy publica lo que debe y cierra lo demás.
3. El flujo completo del MVP, por HTTPS y con los permisos de cada persona (`./gradlew mvpFlow` de `stuv-enterprise-cx`).
4. `backup-db.sh` respalda la base y los archivos.
5. Se borra todo, se restaura y cada tabla queda idéntica. El flujo vuelve a pasar en la base restaurada.

No usa AWS (S3 es una carpeta) ni el Management real (lo imita el recorrido). No prueba DNS, el certificado de Let's Encrypt, ARM64, SSM, el correo ni la capacidad del servidor.

Uso: `ensayo/cx/ensayar.sh` sin argumentos muestra las opciones.
