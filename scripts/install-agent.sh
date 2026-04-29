#!/usr/bin/env sh
set -eu

if [ "$(id -u)" -ne 0 ]; then
  echo "Run as root: sudo $0 <agent-binary>" >&2
  exit 1
fi

if [ "${1:-}" = "" ]; then
  echo "Usage: $0 <agent-binary>" >&2
  exit 1
fi

BINARY="$1"
INSTALL_DIR="/opt/piradiohub-agent"
CONFIG_DIR="/etc/piradiohub"
SERVICE="/etc/systemd/system/piradiohub-agent.service"

install -d "$INSTALL_DIR" "$CONFIG_DIR"
install -m 0755 "$BINARY" "$INSTALL_DIR/piradiohub-agent"

if ! id piradiohub-agent >/dev/null 2>&1; then
  useradd -r -s /usr/sbin/nologin piradiohub-agent
fi

if [ ! -f "$CONFIG_DIR/agent.yaml" ]; then
  cp examples/agent.yaml "$CONFIG_DIR/agent.yaml"
fi

cat > "$SERVICE" <<'SERVICE'
[Unit]
Description=PiRadioHub Raspberry Pi Agent
After=network.target mpd.service

[Service]
User=piradiohub-agent
WorkingDirectory=/opt/piradiohub-agent
ExecStart=/opt/piradiohub-agent/piradiohub-agent --config /etc/piradiohub/agent.yaml
Restart=always
RestartSec=5
UMask=0077
PrivateTmp=true
ProtectHome=true
ProtectSystem=full

[Install]
WantedBy=multi-user.target
SERVICE

systemctl daemon-reload
echo "Installed piradiohub-agent.service. Edit /etc/piradiohub/agent.yaml, then run:"
echo "  sudo systemctl enable --now piradiohub-agent"
echo "Also configure restricted sudoers for systemctl restart mpd and reboot."
