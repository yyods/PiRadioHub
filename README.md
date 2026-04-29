# PiRadioHub

PiRadioHub is a Flutter + Go + SQLite system for controlling Raspberry Pi MPD
internet radio players from one mobile app. The controller stores devices,
stations, playback intent, command history, and status cache. Each Raspberry Pi
agent controls local MPD playback and reports live status back to the
controller.

The mobile app is named **PiRadioHub**. Source launcher artwork lives at
`app/piradiohub_flutter/assets/branding/app_icon.png`; platform launcher icons
are generated under each native target.

## Architecture

```mermaid
flowchart LR
    app[Flutter app] -->|Controller API| controller[Controller]
    controller -->|Agent commands| agent[Raspberry Pi agent]
    agent -->|mpc / MPD protocol| mpd[MPD]
    mpd -->|idle events| agent
    agent -->|SSE status| controller
    controller -->|SSE status| app
```

- The app talks only to the controller on `:8000`.
- The controller stores SQLite data and forwards commands to agents.
- Each agent runs on a Raspberry Pi next to MPD and exposes `:8081`.
- MPD port `6600` should stay private to the LAN or VPN.
- Server-Sent Events keep the dashboard updated; `poll_interval` is only a slow
  recovery fallback if an event stream drops.

For a first real setup, one Raspberry Pi can run controller + agent + MPD. Extra
Raspberry Pis only need the agent + MPD.

## Repository Layout

```text
app/piradiohub_flutter/   Flutter mobile/client app and bundled assets
agent/                    Go Raspberry Pi agent for MPD/system operations
controller/               Go controller API and SQLite storage
controller/migrations/    Versioned SQLite schema migrations
examples/                 Example controller/agent configs and stations
scripts/                  systemd install and uninstall helpers
Makefile                  Common local development commands
```

## Features

- Multi-device dashboard with per-device Play, Stop, Pause, Resume, volume, and
  recovery commands.
- Station and device add/edit/delete plus drag reordering.
- Persistent resume context with `last_station_id` and `desired_station_id`, so
  a stopped device still shows and resumes the previous station.
- Current song/program title from MPD metadata.
- Event-driven status updates through MPD `idle`, agent SSE, and controller SSE.
- Command tracking with command IDs and recent command history.
- Station validation metadata from lightweight stream probes.
- Agent health metadata: version, hostname, uptime, disk space, and MPD state.

## Prerequisites

Local development:

- Flutter SDK
- Go 1.25 or newer
- Xcode for iOS simulator work on macOS

Raspberry Pi deployment:

- Raspberry Pi OS 64-bit with SSH enabled
- `git`, `golang-go`, `mpd`, `mpc`, `curl`, `sudo`, `openssl`,
  `ca-certificates`, and `systemd`
- Go 1.25 or newer, matching `go.mod`. If Raspberry Pi OS installs an older Go
  release, install a current Go toolchain from go.dev before building.
- Stable/reserved IP address for each Raspberry Pi
- LAN/VPN access from the app to controller `8000` and agent `8081`

Install Pi packages:

```bash
sudo apt update
sudo apt full-upgrade -y
sudo apt install -y git golang-go mpd mpc curl sudo openssl ca-certificates
```

## Development Commands

```bash
make app-get           # Resolve Flutter dependencies
make app-run           # Run the Flutter app
make app-test          # Run Flutter tests
make controller-run    # Run controller with examples/controller.yaml
make controller-test   # Run controller tests
make controller-build  # Build bin/piradiohub-controller
make agent-run         # Run agent with examples/agent.yaml
make agent-test        # Run agent tests
make agent-build       # Build bin/piradiohub-agent
make test              # Run app, controller, and agent tests
```

Run the Flutter app against the real controller:

```bash
cd app/piradiohub_flutter
flutter run \
  --dart-define=PIRADIOHUB_USE_CONTROLLER=true \
  --dart-define=PIRADIOHUB_CONTROLLER_URL=http://<PI_IP>:8000/api/v1 \
  --dart-define=PIRADIOHUB_AUTH_TOKEN=<APP_TOKEN>
```

## First Raspberry Pi Setup

Use `<SSH_USER>` as either `root`, `pi`, or another account with suitable
permissions.

1. Start MPD and confirm it responds:

```bash
ssh <SSH_USER>@<PI_IP>
sudo systemctl enable --now mpd
mpc status
```

2. Clone and build:

```bash
git clone https://github.com/yyods/PiRadioHub.git ~/PiRadioHub
cd ~/PiRadioHub
mkdir -p bin
make controller-build
make agent-build
```

3. Install services:

```bash
sudo scripts/install-controller.sh bin/piradiohub-controller
sudo scripts/install-agent.sh bin/piradiohub-agent
```

4. Generate separate tokens:

```bash
APP_TOKEN="$(openssl rand -hex 32)"
AGENT_TOKEN="$(openssl rand -hex 32)"
printf "APP_TOKEN=%s\nAGENT_TOKEN=%s\n" "$APP_TOKEN" "$AGENT_TOKEN"
```

5. Configure `/etc/piradiohub/controller.yaml`:

```yaml
addr: ":8000"
database_path: "/var/lib/piradiohub/piradiohub.db"
migrations_dir: "/opt/piradiohub-controller/migrations"
auth_token: "<APP_TOKEN>"
agent_token: "<AGENT_TOKEN>"
agent_timeout: "5s"
poll_interval: "60s"
```

6. Configure `/etc/piradiohub/agent.yaml`:

```yaml
addr: ":8081"
agent_name: "living-room-pi"
auth_token: "<AGENT_TOKEN>"
mpd_host: "127.0.0.1"
mpd_port: 6600
mpc_path: "/usr/bin/mpc"
sudo_path: "/usr/bin/sudo"
systemctl_path: "/usr/bin/systemctl"
reboot_path: "/usr/sbin/reboot"
command_timeout: "5s"
```

7. Allow only the recovery commands the agent needs:

```bash
sudo tee /etc/sudoers.d/piradiohub-agent >/dev/null <<'EOF'
piradiohub-agent ALL=(root) NOPASSWD: /usr/bin/systemctl restart mpd, /usr/sbin/reboot
EOF
sudo chmod 440 /etc/sudoers.d/piradiohub-agent
sudo visudo -cf /etc/sudoers.d/piradiohub-agent
```

8. Start and verify:

```bash
sudo systemctl enable --now piradiohub-controller
sudo systemctl enable --now piradiohub-agent

curl http://127.0.0.1:8000/health
curl http://127.0.0.1:8081/health
curl -H "Authorization: Bearer <AGENT_TOKEN>" \
  http://127.0.0.1:8081/mpd/status
```

9. In the app Settings screen, use:

```text
Controller URL: http://<PI_IP>:8000/api/v1
Auth token: <APP_TOKEN>
```

Then add a device with host `<PI_IP>`, agent port `8081`, and MPD port `6600`.

## Adding More Raspberry Pis

For the second and later Pis:

1. Install Raspberry Pi prerequisites and start MPD.
2. Build or copy `piradiohub-agent`.
3. Install only `piradiohub-agent`.
4. Use the same `AGENT_TOKEN` configured on the controller.
5. Add the new device in the app with its IP and agent port.

The controller can remain on the first Raspberry Pi unless you decide to move it
to a dedicated host later.

## API Summary

Controller:

- `GET /health`
- `GET /api/v1/events`
- `GET /api/v1/commands`
- `GET|POST /api/v1/devices`
- `PUT|DELETE /api/v1/devices/{deviceID}`
- `PUT /api/v1/devices/order`
- `GET /api/v1/devices/{deviceID}/status`
- `POST /api/v1/devices/{deviceID}/play`
- `POST /api/v1/devices/{deviceID}/stop`
- `POST /api/v1/devices/{deviceID}/pause`
- `POST /api/v1/devices/{deviceID}/resume`
- `POST /api/v1/devices/{deviceID}/restart-stream`
- `POST /api/v1/devices/{deviceID}/restart-mpd`
- `POST /api/v1/devices/{deviceID}/reboot`
- `POST /api/v1/devices/{deviceID}/volume`
- `GET|POST /api/v1/stations`
- `PUT|DELETE /api/v1/stations/{stationID}`
- `PUT /api/v1/stations/order`
- `POST /api/v1/stations/{stationID}/validate`
- `POST /api/v1/group/stop-all`

Agent:

- `GET /health`
- `GET /mpd/status`
- `GET /mpd/events`
- `POST /mpd/play`
- `POST /mpd/stop`
- `POST /mpd/pause`
- `POST /mpd/resume`
- `POST /mpd/restart-stream`
- `POST /mpd/volume`
- `POST /mpd/restart`
- `POST /system/reboot`

## Data Model Notes

- `devices` stores configuration and desired playback intent.
- `device_status` stores live MPD/agent status.
- `stations` stores stream URLs, sort order, favorites, and validation results.
- `command_logs` stores accepted/failed command records and command IDs.

This split is intentional: MPD reports actual state, while the controller keeps
the user intent needed for clean resume behavior after Stop, reboot, or status
loss.

## Security Notes

- Use different app and agent tokens.
- Keep controller `8000`, agent `8081`, and MPD `6600` on a trusted LAN or VPN.
- Do not expose PiRadioHub directly to the public internet.
- Keep the agent sudoers file restricted to `systemctl restart mpd` and
  `reboot`.
- Rotate tokens by updating `/etc/piradiohub/controller.yaml`,
  `/etc/piradiohub/agent.yaml`, and the app settings.

## Troubleshooting

Check services:

```bash
systemctl status piradiohub-controller
systemctl status piradiohub-agent
journalctl -u piradiohub-controller -n 100 --no-pager
journalctl -u piradiohub-agent -n 100 --no-pager
```

Check MPD directly:

```bash
mpc status
mpc current
mpc volume
```

Check controller data from another machine:

```bash
curl -H "Authorization: Bearer <APP_TOKEN>" \
  http://<PI_IP>:8000/api/v1/devices
curl -H "Authorization: Bearer <APP_TOKEN>" \
  http://<PI_IP>:8000/api/v1/commands
```

If the app does not update automatically, confirm that
`GET /api/v1/events` stays connected and that the agent endpoint
`GET /mpd/events` emits status changes when MPD changes state.
