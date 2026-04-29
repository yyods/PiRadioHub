#!/usr/bin/env sh
set -eu

if [ "$(id -u)" -ne 0 ]; then
  echo "Run as root: sudo $0 <controller-binary>" >&2
  exit 1
fi

if [ "${1:-}" = "" ]; then
  echo "Usage: $0 <controller-binary>" >&2
  exit 1
fi

BINARY="$1"
INSTALL_DIR="/opt/piradiohub-controller"
CONFIG_DIR="/etc/piradiohub"
DATA_DIR="/var/lib/piradiohub"
SERVICE="/etc/systemd/system/piradiohub-controller.service"

install -d "$INSTALL_DIR" "$INSTALL_DIR/migrations" "$CONFIG_DIR" "$DATA_DIR"
install -m 0755 "$BINARY" "$INSTALL_DIR/piradiohub-controller"
cp -R controller/migrations/. "$INSTALL_DIR/migrations/"

if ! id piradiohub >/dev/null 2>&1; then
  useradd -r -s /usr/sbin/nologin piradiohub
fi
chown -R piradiohub:piradiohub "$DATA_DIR"

if [ ! -f "$CONFIG_DIR/controller.yaml" ]; then
  cat > "$CONFIG_DIR/controller.yaml" <<'CONFIG'
addr: ":8000"
database_path: "/var/lib/piradiohub/piradiohub.db"
migrations_dir: "/opt/piradiohub-controller/migrations"
auth_token: "change-me-app-token"
agent_token: "change-me-agent-token"
agent_timeout: "5s"
poll_interval: "60s"
CONFIG
fi

cat > "$SERVICE" <<'SERVICE'
[Unit]
Description=PiRadioHub Controller
After=network.target

[Service]
User=piradiohub
WorkingDirectory=/opt/piradiohub-controller
ExecStart=/opt/piradiohub-controller/piradiohub-controller --config /etc/piradiohub/controller.yaml
Restart=always
RestartSec=5
UMask=0077
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ProtectHome=true
ReadWritePaths=/var/lib/piradiohub

[Install]
WantedBy=multi-user.target
SERVICE

systemctl daemon-reload
echo "Installed piradiohub-controller.service. Edit /etc/piradiohub/controller.yaml, then run:"
echo "  sudo systemctl enable --now piradiohub-controller"
