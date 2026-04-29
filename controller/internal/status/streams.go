package status

import (
	"context"
	"log/slog"
	"time"

	"github.com/piradiohub/piradiohub/controller/internal/agentclient"
	"github.com/piradiohub/piradiohub/controller/internal/db"
)

func RunAgentStreams(
	ctx context.Context,
	logger *slog.Logger,
	store *db.Store,
	client *agentclient.Client,
	broker *Broker,
	reconcileInterval time.Duration,
) {
	if broker == nil {
		return
	}
	if reconcileInterval <= 0 {
		reconcileInterval = 15 * time.Second
	}

	logger.Info("agent event stream manager started", "reconcile_interval", reconcileInterval)
	streams := map[int64]context.CancelFunc{}
	defer func() {
		for _, cancel := range streams {
			cancel()
		}
		logger.Info("agent event stream manager stopped")
	}()

	reconcile := func() {
		devices, err := store.ListDevices(ctx)
		if err != nil {
			logger.Warn("list devices for agent streams", "error", err)
			return
		}

		wanted := map[int64]db.Device{}
		for _, device := range devices {
			if device.Enabled {
				wanted[device.ID] = device
			}
		}

		for id, cancel := range streams {
			if _, ok := wanted[id]; !ok {
				cancel()
				delete(streams, id)
			}
		}
		for id, device := range wanted {
			if _, ok := streams[id]; ok {
				continue
			}
			streamCtx, cancel := context.WithCancel(ctx)
			streams[id] = cancel
			go runDeviceStream(streamCtx, logger, store, client, broker, device)
		}
	}

	reconcile()
	ticker := time.NewTicker(reconcileInterval)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			reconcile()
		}
	}
}

func runDeviceStream(
	ctx context.Context,
	logger *slog.Logger,
	store *db.Store,
	client *agentclient.Client,
	broker *Broker,
	device db.Device,
) {
	for {
		err := client.StreamStatus(ctx, device, func(status db.DeviceStatus) {
			if err := store.UpsertStatus(ctx, status); err != nil {
				logger.Warn("store streamed status", "device_id", device.ID, "error", err)
				return
			}
			broadcastDevices(ctx, logger, store, broker)
		})
		if ctx.Err() != nil {
			return
		}
		logger.Warn("agent event stream disconnected", "device_id", device.ID, "device", device.Name, "error", err)
		if !sleepWithContext(ctx, 3*time.Second) {
			return
		}
	}
}

func broadcastDevices(ctx context.Context, logger *slog.Logger, store *db.Store, broker *Broker) {
	devices, err := store.ListDevices(ctx)
	if err != nil {
		logger.Warn("list devices for event broadcast", "error", err)
		return
	}
	broker.BroadcastJSON(devices)
}

func sleepWithContext(ctx context.Context, duration time.Duration) bool {
	timer := time.NewTimer(duration)
	defer timer.Stop()
	select {
	case <-ctx.Done():
		return false
	case <-timer.C:
		return true
	}
}
