#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
UNIT_NAME=myscript-home-server.service
UNIT_DEST="/etc/systemd/system/$UNIT_NAME"

if ! systemctl is-enabled --quiet docker; then
  sudo systemctl enable docker
fi

if [[ -e /opt/myscript-home-server && ! -L /opt/myscript-home-server ]]; then
  printf '/opt/myscript-home-server exists and is not a symlink; inspect it before continuing.\n' >&2
  exit 1
fi
sudo ln -sfn "$SCRIPT_DIR" /opt/myscript-home-server
sudo install -o root -g root -m 0644 \
  "$SCRIPT_DIR/$UNIT_NAME" "$UNIT_DEST"
sudo systemctl daemon-reload
sudo systemctl enable --now "$UNIT_NAME"
sudo systemctl --no-pager --full status "$UNIT_NAME"
