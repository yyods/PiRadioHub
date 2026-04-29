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

	"github.com/piradiohub/piradiohub/agent/internal/api"
	"github.com/piradiohub/piradiohub/agent/internal/config"
	"github.com/piradiohub/piradiohub/agent/internal/mpd"
	"github.com/piradiohub/piradiohub/agent/internal/system"
)

func main() {
	logger := slog.New(slog.NewTextHandler(os.Stdout, nil))

	cfg, err := config.Load(os.Args[1:])
	if err != nil {
		logger.Error("load config", "error", err)
		os.Exit(1)
	}

	serverAPI := api.NewServer(api.Options{
		Logger:    logger,
		AuthToken: cfg.AuthToken,
		MPD:       mpd.NewClient(cfg.MPCPath, cfg.CommandTimeout),
		System:    system.NewController(cfg.SudoPath, cfg.SystemctlPath, cfg.RebootPath, cfg.CommandTimeout),
		Version:   "0.1.0",
		AgentName: cfg.AgentName,
		MPDHost:   cfg.MPDHost,
		MPDPort:   cfg.MPDPort,
	})

	server := &http.Server{
		Addr:              cfg.Addr,
		Handler:           serverAPI.Routes(),
		ReadHeaderTimeout: 5 * time.Second,
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	go func() {
		logger.Info("agent listening", "addr", cfg.Addr)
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
	logger.Info("agent stopped")
}
