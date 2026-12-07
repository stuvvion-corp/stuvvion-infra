#!/usr/bin/env bash
# =============================================================================
# STUVVION Management · Configuración base de nodos EC2 (Ubuntu 24.04 ARM64)
#
# Qué hace (idempotente: se puede ejecutar varias veces sin duplicar cambios):
#   1. Paquetes base y actualización del sistema.
#   2. Swap de 2 GB en /swapfile (EBS gp3) persistente en /etc/fstab.
#   3. Parámetros de kernel: vm.swappiness=10, vm.vfs_cache_pressure=50.
#   4. Docker Engine + Compose + Buildx desde el repositorio oficial de Docker.
#   5. Rotación de logs de contenedores (daemon.json: 10 MB x 3 archivos).
#   6. Límite de journald (500 MB / 14 días).
#   7. Rotación de logs del respaldo con logrotate.
#   8. Carpetas base de la aplicación en /opt/stuvvion.
#
# Uso:  sudo bash setup-os-swap-logs.sh [--docker-user ubuntu]
# Requisitos: Ubuntu 24.04 LTS (arm64), acceso a Internet (o a repos de apt y Docker).
# =============================================================================
set -euo pipefail

SWAP_FILE="/swapfile"
SWAP_SIZE="2G"
DOCKER_USER="ubuntu"
APP_DIR="/opt/stuvvion"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --docker-user) DOCKER_USER="$2"; shift 2 ;;
    *) echo "Argumento no reconocido: $1"; exit 1 ;;
  esac
done

log() { echo "[$(date -u +%FT%TZ)] $*"; }

if [[ $EUID -ne 0 ]]; then
  echo "Este script debe ejecutarse como root (sudo)."; exit 1
fi

ARCH="$(uname -m)"
if [[ "$ARCH" != "aarch64" ]]; then
  log "ADVERTENCIA: arquitectura detectada '$ARCH'. Este documento está diseñado para aarch64 (Graviton)."
fi

# -----------------------------------------------------------------------------
# 1. Paquetes base
# -----------------------------------------------------------------------------
log "1/8 Paquetes base"
export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get upgrade -y
apt-get install -y ca-certificates curl gnupg lsb-release htop unzip jq logrotate

# -----------------------------------------------------------------------------
# 2. Swap de 2 GB persistente
# -----------------------------------------------------------------------------
log "2/8 Swap de ${SWAP_SIZE} en ${SWAP_FILE}"
if [[ ! -f "$SWAP_FILE" ]]; then
  fallocate -l "$SWAP_SIZE" "$SWAP_FILE" || dd if=/dev/zero of="$SWAP_FILE" bs=1M count=2048
fi
chmod 600 "$SWAP_FILE"
if ! swapon --show=NAME --noheadings | grep -qx "$SWAP_FILE"; then
  mkswap "$SWAP_FILE" >/dev/null
  swapon "$SWAP_FILE"
fi
if ! grep -qE "^${SWAP_FILE}[[:space:]]" /etc/fstab; then
  echo "${SWAP_FILE} none swap sw 0 0" >> /etc/fstab
fi

# -----------------------------------------------------------------------------
# 3. Parámetros de kernel (archivo propio, no se edita sysctl.conf)
# -----------------------------------------------------------------------------
log "3/8 Parámetros de kernel (swappiness=10, vfs_cache_pressure=50)"
cat > /etc/sysctl.d/99-stuvvion.conf <<'EOF'
# STUVVION · prioriza RAM física sobre swap y conserva caché de inodos
vm.swappiness=10
vm.vfs_cache_pressure=50
EOF
sysctl --system >/dev/null

# -----------------------------------------------------------------------------
# 4. Docker Engine, Compose y Buildx (repositorio oficial)
# -----------------------------------------------------------------------------
log "4/8 Docker Engine"
if ! command -v docker >/dev/null 2>&1; then
  install -m 0755 -d /etc/apt/keyrings
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
  chmod a+r /etc/apt/keyrings/docker.asc
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo "$VERSION_CODENAME") stable" \
    > /etc/apt/sources.list.d/docker.list
  apt-get update -y
  apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
fi

# -----------------------------------------------------------------------------
# 5. Rotación de logs de contenedores (protege el volumen EBS)
# -----------------------------------------------------------------------------
log "5/8 Rotación de logs de Docker"
mkdir -p /etc/docker
DAEMON_JSON='{
  "log-driver": "json-file",
  "log-opts": {
    "max-size": "10m",
    "max-file": "3"
  },
  "storage-driver": "overlay2"
}'
if [[ "$(cat /etc/docker/daemon.json 2>/dev/null || true)" != "$DAEMON_JSON" ]]; then
  printf '%s\n' "$DAEMON_JSON" > /etc/docker/daemon.json
  systemctl restart docker
  log "daemon.json actualizado; Docker reiniciado"
fi
systemctl enable --now docker
usermod -aG docker "$DOCKER_USER" || log "AVISO: no se pudo agregar '$DOCKER_USER' al grupo docker"

# -----------------------------------------------------------------------------
# 6. Límite de journald
# -----------------------------------------------------------------------------
log "6/8 Límite de journald (500 MB / 14 días)"
mkdir -p /etc/systemd/journald.conf.d
cat > /etc/systemd/journald.conf.d/99-stuvvion.conf <<'EOF'
[Journal]
SystemMaxUse=500M
MaxRetentionSec=14day
EOF
systemctl restart systemd-journald

# -----------------------------------------------------------------------------
# 7. Rotación del log de respaldos (logrotate)
# -----------------------------------------------------------------------------
log "7/8 Rotación de /var/log/stuvvion-backup.log"
cat > /etc/logrotate.d/stuvvion-backup <<'EOF'
/var/log/stuvvion-backup.log {
    daily
    rotate 14
    compress
    delaycompress
    missingok
    notifempty
    copytruncate
}
EOF
touch /var/log/stuvvion-backup.log
chown "$DOCKER_USER":"$DOCKER_USER" /var/log/stuvvion-backup.log

# -----------------------------------------------------------------------------
# 8. Carpetas de la aplicación
#    data/pg y data/redis NO se cambian de dueño: los contenedores oficiales
#    ajustan su propio UID al iniciar.
# -----------------------------------------------------------------------------
log "8/8 Carpetas base en ${APP_DIR}"
mkdir -p "${APP_DIR}"/{data/pg,data/redis,backups,config,scripts}
chown -R "$DOCKER_USER":"$DOCKER_USER" "${APP_DIR}/backups" "${APP_DIR}/config" "${APP_DIR}/scripts"

# -----------------------------------------------------------------------------
# Verificación final
# -----------------------------------------------------------------------------
echo
log "VERIFICACIÓN"
echo "Arquitectura : $(uname -m)"
echo "Swap         : $(swapon --show --noheadings | tr -s ' ' || echo 'sin swap')"
echo "swappiness   : $(sysctl -n vm.swappiness)"
echo "vfs_pressure : $(sysctl -n vm.vfs_cache_pressure)"
echo "Docker arch  : $(docker info --format '{{.Architecture}}' 2>/dev/null || echo 'no disponible')"
echo "Log driver   : $(docker info --format '{{.LoggingDriver}}' 2>/dev/null || echo 'no disponible')"
log "Configuración base completada. Si el usuario '$DOCKER_USER' se agregó a docker, cerrar y abrir sesión."
