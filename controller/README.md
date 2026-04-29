# PiRadioHub Controller

The controller is the central API for the Flutter app. It stores devices,
stations, status cache, and command logs in SQLite, then forwards playback and
recovery commands to Raspberry Pi agents.

The controller stores desired playback intent separately from live MPD state.
`desired_state`, `desired_station_id`, and `preferred_volume` describe what the
app should resume, while `device_status` describes what MPD reports now.

## Development

```bash
go run ./cmd/piradiohub-controller --config ../examples/controller.yaml
go test ./...
```

The local default database is `./piradiohub.db`. For installed deployments,
use `/var/lib/piradiohub/piradiohub.db` and copy migrations alongside the
controller binary.

## API Surface

- `GET /health`
- `GET /api/v1/events` for device status Server-Sent Events
- `GET /api/v1/commands`
- `GET|POST /api/v1/devices`
- `PUT|DELETE /api/v1/devices/{deviceID}`
- `GET /api/v1/devices/{deviceID}/status`
- `POST /api/v1/devices/{deviceID}/play`
- `POST /api/v1/devices/{deviceID}/stop`
- `POST /api/v1/devices/{deviceID}/pause`
- `POST /api/v1/devices/{deviceID}/resume`
- `POST /api/v1/devices/{deviceID}/restart-stream`
- `POST /api/v1/devices/{deviceID}/restart-mpd`
- `POST /api/v1/devices/{deviceID}/reboot`
- `GET|POST /api/v1/stations`
- `PUT|DELETE /api/v1/stations/{stationID}`
- `POST /api/v1/stations/{stationID}/validate`
- `POST /api/v1/group/stop-all`
