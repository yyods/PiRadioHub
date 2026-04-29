package config

import (
	"bufio"
	"flag"
	"fmt"
	"os"
	"strconv"
	"strings"
	"time"
)

type Config struct {
	Addr          string
	DatabasePath  string
	MigrationsDir string
	AuthToken     string
	AgentToken    string
	AgentTimeout  time.Duration
	PollInterval  time.Duration
}

func Load(args []string) (Config, error) {
	cfg := Config{
		Addr:          env("PIRADIOHUB_CONTROLLER_ADDR", ":8000"),
		DatabasePath:  env("PIRADIOHUB_DATABASE_PATH", "./piradiohub.db"),
		MigrationsDir: env("PIRADIOHUB_MIGRATIONS_DIR", "./migrations"),
		AuthToken:     os.Getenv("PIRADIOHUB_AUTH_TOKEN"),
		AgentToken:    os.Getenv("PIRADIOHUB_AGENT_TOKEN"),
		AgentTimeout:  envDuration("PIRADIOHUB_AGENT_TIMEOUT", 5*time.Second),
		PollInterval:  envDuration("PIRADIOHUB_POLL_INTERVAL", 60*time.Second),
	}

	configPath := findFlag(args, "--config")
	if configPath != "" {
		values, err := readFlatConfig(configPath)
		if err != nil {
			return Config{}, err
		}
		applyValues(&cfg, values)
	}

	fs := flag.NewFlagSet("piradiohub-controller", flag.ContinueOnError)
	fs.StringVar(&configPath, "config", configPath, "path to controller config")
	fs.StringVar(&cfg.Addr, "addr", cfg.Addr, "HTTP listen address")
	fs.StringVar(&cfg.DatabasePath, "db", cfg.DatabasePath, "SQLite database path")
	fs.StringVar(&cfg.MigrationsDir, "migrations", cfg.MigrationsDir, "database migrations directory")
	fs.StringVar(&cfg.AuthToken, "auth-token", cfg.AuthToken, "app to controller bearer token")
	fs.StringVar(&cfg.AgentToken, "agent-token", cfg.AgentToken, "controller to agent bearer token")
	fs.DurationVar(&cfg.AgentTimeout, "agent-timeout", cfg.AgentTimeout, "agent request timeout")
	fs.DurationVar(&cfg.PollInterval, "poll-interval", cfg.PollInterval, "status polling interval")
	if err := fs.Parse(args); err != nil {
		return Config{}, err
	}

	if cfg.DatabasePath == "" {
		return Config{}, fmt.Errorf("database path is required")
	}
	return cfg, nil
}

func findFlag(args []string, name string) string {
	for index, arg := range args {
		if arg == name && index+1 < len(args) {
			return args[index+1]
		}
		prefix := name + "="
		if strings.HasPrefix(arg, prefix) {
			return strings.TrimPrefix(arg, prefix)
		}
	}
	return ""
}

func readFlatConfig(path string) (map[string]string, error) {
	file, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer file.Close()

	values := map[string]string{}
	scanner := bufio.NewScanner(file)
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		key, value, ok := strings.Cut(line, ":")
		if !ok {
			continue
		}
		values[strings.TrimSpace(key)] = strings.Trim(strings.TrimSpace(value), `"'`)
	}
	return values, scanner.Err()
}

func applyValues(cfg *Config, values map[string]string) {
	for key, value := range values {
		switch key {
		case "addr":
			cfg.Addr = value
		case "database_path":
			cfg.DatabasePath = value
		case "migrations_dir":
			cfg.MigrationsDir = value
		case "auth_token":
			cfg.AuthToken = value
		case "agent_token":
			cfg.AgentToken = value
		case "agent_timeout":
			cfg.AgentTimeout = parseDuration(value, cfg.AgentTimeout)
		case "poll_interval":
			cfg.PollInterval = parseDuration(value, cfg.PollInterval)
		}
	}
}

func env(key, fallback string) string {
	if value := os.Getenv(key); value != "" {
		return value
	}
	return fallback
}

func envDuration(key string, fallback time.Duration) time.Duration {
	return parseDuration(os.Getenv(key), fallback)
}

func parseDuration(value string, fallback time.Duration) time.Duration {
	if value == "" {
		return fallback
	}
	if d, err := time.ParseDuration(value); err == nil {
		return d
	}
	if seconds, err := strconv.Atoi(value); err == nil {
		return time.Duration(seconds) * time.Second
	}
	return fallback
}
