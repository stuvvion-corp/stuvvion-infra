#!/usr/bin/env bash
# Generates the self-signed origin certificate (5 years) the gateway pins. Run on the origin node. Usage: sudo bash make-origin-cert.sh node1
set -euo pipefail
NODE="${1:?usage: make-origin-cert.sh node1|node2}"
DIR=/opt/stuvvion/config/certs; install -d -m 750 "$DIR"
openssl req -x509 -newkey rsa:3072 -nodes -days 1825 -keyout "$DIR/origin.key" -out "$DIR/origin.crt" \
  -subj "/CN=origin.stuvvion.internal" -addext "subjectAltName=DNS:origin.stuvvion.internal"
chmod 640 "$DIR/origin.key"; chmod 644 "$DIR/origin.crt"
echo "Copy $DIR/origin.crt to the gateway as /opt/stuvvion/config/origin-certs/${NODE}.crt (public certificate, safe to transfer)."
