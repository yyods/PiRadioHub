#!/usr/bin/env sh
set -eu

if [ "$(id -u)" -ne 0 ]; then
  echo "Run as root: sudo $0" >&2
  exit 1
fi

systemctl disable --now piradiohub-controller 2>/dev/null || true
systemctl disable --now piradiohub-agent 2>/dev/null || true
rm -f /etc/systemd/system/piradiohub-controller.service
rm -f /etc/systemd/system/piradiohub-agent.service
systemctl daemon-reload

echo "Services removed. Configuration and data directories were left intact:"
echo "  /etc/piradiohub"
echo "  /var/lib/piradiohub"
