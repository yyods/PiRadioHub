package main

import (
	"context"
	"errors"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/piradiohub/piradiohub/controller/internal/agentclient"
	"github.com/piradiohub/piradiohub/controller/internal/api"
	"github.com/piradiohub/piradiohub/controller/internal/config"
	"github.com/piradiohub/piradiohub/controller/internal/db"
	"github.com/piradiohub/piradiohub/controller/internal/status"
)

func main() {
	logger := slog.New(slog.NewTextHandler(os.Stdout, nil))

	cfg, err := config.Load(os.Args[1:])
	if err != nil {
		logger.Error("load config", "error", err)
		os.Exit(1)
	}

	ctx := context.Background()
	store, err := db.Open(ctx, cfg.DatabasePath)
	if err != nil {
		logger.Error("open database", "error", err)
		os.Exit(1)
	}
	defer store.Close()

	if err := store.Migrate(ctx, cfg.MigrationsDir); err != nil {
		logger.Error("run migrations", "error", err)
		os.Exit(1)
	}

	agentClient := agentclient.New(cfg.AgentToken, cfg.AgentTimeout)
	eventBroker := status.NewBroker()
	handler := api.NewServer(api.Options{
		Store:       store,
		Logger:      logger,
		AuthToken:   cfg.AuthToken,
		AgentClient: agentClient,
		Events:      eventBroker,
	})

	server := &http.Server{
		Addr:              cfg.Addr,
		Handler:           handler.Routes(),
		ReadHeaderTimeout: 5 * time.Second,
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	go status.RunAgentStreams(ctx, logger, store, agentClient, eventBroker, 15*time.Second)
	go status.RunPoller(ctx, logger, store, agentClient, eventBroker, cfg.PollInterval)

	go func() {
		logger.Info("controller listening", "addr", cfg.Addr)
		if err := server.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			logger.Error("http server failed", "error", err)
			stop()
		}
	}()

	<-ctx.Done()

	shutdownCtx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	if err := server.Shutdown(shutdownCtx); err != nil {
		logger.Error("http shutdown", "error", err)
		os.Exit(1)
	}
	logger.Info("controller stopped")
}
