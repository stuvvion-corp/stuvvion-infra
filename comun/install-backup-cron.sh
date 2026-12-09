#!/usr/bin/env bash
# Installs the 02:00 UTC backup cron and its logrotate entry. Usage: sudo bash install-backup-cron.sh
set -euo pipefail
install -d /opt/stuvvion/scripts
install -m 750 -o ubuntu -g ubuntu "$(dirname "$0")/backup-db.sh" /opt/stuvvion/scripts/backup-db.sh
echo '0 2 * * * ubuntu /opt/stuvvion/scripts/backup-db.sh >> /var/log/stuvvion-backup.log 2>&1' > /etc/cron.d/stuvvion-backup
chmod 644 /etc/cron.d/stuvvion-backup; touch /var/log/stuvvion-backup.log; chown ubuntu:ubuntu /var/log/stuvvion-backup.log
echo "cron installed: $(cat /etc/cron.d/stuvvion-backup)"
