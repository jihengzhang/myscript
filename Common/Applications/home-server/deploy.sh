#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

MEDIA_DIR=/srv/myscript-media
mkdir -p certs
if [[ ! -d "$MEDIA_DIR" ]]; then
  printf 'Media directory %s is missing; create it with sudo install -d -o %s -g %s %s\n' \
    "$MEDIA_DIR" "$(id -un)" "$(id -gn)" "$MEDIA_DIR" >&2
  exit 1
fi
chmod 0775 "$MEDIA_DIR"

umask 077
touch .env
chmod 600 .env
if ! grep -q '^WEB_PASSWORD=' .env; then
  printf 'WEB_PASSWORD=%s\n' "$(openssl rand -hex 18)" >> .env
fi
sed -i '/^SFTP_PASSWORD=/d; /^SFTP_UID=/d; /^SFTP_GID=/d' .env

WEB_PASSWORD="$(sed -n 's/^WEB_PASSWORD=//p' .env | head -n 1)"
WEB_HASH="$(openssl passwd -apr1 -salt "$(openssl rand -hex 4)" "$WEB_PASSWORD")"
printf 'media:%s\n' "$WEB_HASH" > .htpasswd
chmod 644 .htpasswd

cat > certs/openssl.cnf <<'EOF'
[req]
distinguished_name = dn
x509_extensions = v3_req
prompt = no

[dn]
CN = www.bjmxai.com

[v3_req]
subjectAltName = @alt_names
keyUsage = digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth

[alt_names]
DNS.1 = localhost
DNS.2 = www.bjmxai.com
IP.1 = 192.168.0.114
IP.2 = 127.0.0.1
EOF
if [[ ! -f certs/server.key || ! -f certs/server.crt ]] || \
  ! openssl x509 -in certs/server.crt -noout -ext subjectAltName 2>/dev/null | grep -Fq 'DNS:www.bjmxai.com'; then
  openssl req -x509 -nodes -newkey rsa:2048 -sha256 -days 3650 \
    -keyout certs/server.key.new -out certs/server.crt.new -config certs/openssl.cnf >/dev/null 2>&1
  chmod 600 certs/server.key.new
  chmod 644 certs/server.crt.new
  mv certs/server.key.new certs/server.key
  mv certs/server.crt.new certs/server.crt
fi
if [[ ! -f certs/server.key || ! -f certs/server.crt ]]; then
  printf 'HTTPS certificate generation failed.\n' >&2
  exit 1
fi
chmod 600 certs/server.key
chmod 644 certs/server.crt

docker compose config -q
DOCKER_CLIENT_TIMEOUT=300 COMPOSE_HTTP_TIMEOUT=300 docker compose pull knowledge-web
docker compose up -d --force-recreate knowledge-web

printf '\nKnowledge HTTPS: https://www.bjmxai.com/ (once public DNS points here)\n'
printf 'LAN HTTPS:      https://192.168.0.114/\n'
printf 'Media browser:  https://www.bjmxai.com/media/ (user: media; Basic Auth)\n'
printf 'SFTP:            192.168.0.114:22  (OpenSSH account: %s)\n' "$(id -un)"
printf 'Media directory: %s\n' "$MEDIA_DIR"
printf 'Web password:    stored in %s/.env (mode 600; do not share or commit)\n' "$SCRIPT_DIR"
printf 'SFTP path:       connect with the account password/key already configured for SSH, then cd to %s\n' "$MEDIA_DIR"
printf 'Certificate:    self-signed with domain SAN; public browsers show a trust warning until replaced by a trusted certificate.\n'
printf 'Exposure:        bound to LAN IP; public access still needs DNS, a trusted certificate and reviewed router forwarding.\n'
