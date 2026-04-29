# PiRadioHub Agent

The agent runs on each Raspberry Pi next to MPD. It exposes a small HTTP API
for playback, status, MPD recovery, and reboot operations.

## Development

```bash
go run ./cmd/piradiohub-agent --config ../examples/agent.yaml
go test ./...
```

The MVP uses `mpc` for MPD control. Recovery commands run through `sudo` with
fixed argument lists, so the service user must have restricted sudoers entries.
The agent does not expose arbitrary shell execution.

## API Surface

- `GET /health` with agent identity, MPD reachability, uptime, and disk space
- `GET /mpd/status`
- `GET /mpd/events` for Server-Sent Events from MPD `idle`
- `POST /mpd/play`
- `POST /mpd/stop`
- `POST /mpd/pause`
- `POST /mpd/resume`
- `POST /mpd/restart-stream`
- `POST /mpd/volume`
- `POST /mpd/restart`
- `POST /system/reboot`
