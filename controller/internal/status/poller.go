package status

import (
	"context"
	"log/slog"
	"time"

	"github.com/piradiohub/piradiohub/controller/internal/agentclient"
	"github.com/piradiohub/piradiohub/controller/internal/db"
)

func RunPoller(
	ctx context.Context,
	logger *slog.Logger,
	store *db.Store,
	client *agentclient.Client,
	broker *Broker,
	interval time.Duration,
) {
	if interval <= 0 {
		logger.Info("status polling disabled")
		return
	}

	logger.Info("status poller started", "interval", interval)
	pollDevices(ctx, logger, store, client, broker)

	ticker := time.NewTicker(interval)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			logger.Info("status poller stopped")
			return
		case <-ticker.C:
			pollDevices(ctx, logger, store, client, broker)
		}
	}
}

func pollDevices(
	ctx context.Context,
	logger *slog.Logger,
	store *db.Store,
	client *agentclient.Client,
	broker *Broker,
) {
	devices, err := store.ListDevices(ctx)
	if err != nil {
		logger.Warn("list devices for status poll", "error", err)
		return
	}

	for _, device := range devices {
		if !device.Enabled {
			continue
		}
		status, err := client.GetStatus(ctx, device)
		if upsertErr := store.UpsertStatus(ctx, status); upsertErr != nil {
			logger.Warn(
				"store polled status",
				"device_id",
				device.ID,
				"error",
				upsertErr,
			)
		} else if broker != nil {
			broadcastDevices(ctx, logger, store, broker)
		}
		if err != nil {
			logger.Warn(
				"poll device status",
				"device_id",
				device.ID,
				"device",
				device.Name,
				"error",
				err,
			)
		}
	}
}
