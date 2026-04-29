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
	Addr           string
	AgentName      string
	AuthToken      string
	MPDHost        string
	MPDPort        int
	MPCPath        string
	SudoPath       string
	SystemctlPath  string
	RebootPath     string
	CommandTimeout time.Duration
}

func Load(args []string) (Config, error) {
	hostname, _ := os.Hostname()
	cfg := Config{
		Addr:           env("PIRADIOHUB_AGENT_ADDR", ":8081"),
		AgentName:      env("PIRADIOHUB_AGENT_NAME", hostname),
		AuthToken:      os.Getenv("PIRADIOHUB_AGENT_TOKEN"),
		MPDHost:        env("PIRADIOHUB_MPD_HOST", "127.0.0.1"),
		MPDPort:        envInt("PIRADIOHUB_MPD_PORT", 6600),
		MPCPath:        env("PIRADIOHUB_MPC_PATH", "/usr/bin/mpc"),
		SudoPath:       env("PIRADIOHUB_SUDO_PATH", "/usr/bin/sudo"),
		SystemctlPath:  env("PIRADIOHUB_SYSTEMCTL_PATH", "/usr/bin/systemctl"),
		RebootPath:     env("PIRADIOHUB_REBOOT_PATH", "/usr/sbin/reboot"),
		CommandTimeout: envDuration("PIRADIOHUB_COMMAND_TIMEOUT", 5*time.Second),
	}

	configPath := findFlag(args, "--config")
	if configPath != "" {
		values, err := readFlatConfig(configPath)
		if err != nil {
			return Config{}, err
		}
		applyValues(&cfg, values)
	}

	fs := flag.NewFlagSet("piradiohub-agent", flag.ContinueOnError)
	fs.StringVar(&configPath, "config", configPath, "path to agent config")
	fs.StringVar(&cfg.Addr, "addr", cfg.Addr, "HTTP listen address")
	fs.StringVar(&cfg.AgentName, "name", cfg.AgentName, "agent display name")
	fs.StringVar(&cfg.AuthToken, "auth-token", cfg.AuthToken, "controller to agent bearer token")
	fs.StringVar(&cfg.MPDHost, "mpd-host", cfg.MPDHost, "MPD host")
	fs.IntVar(&cfg.MPDPort, "mpd-port", cfg.MPDPort, "MPD port")
	fs.StringVar(&cfg.MPCPath, "mpc-path", cfg.MPCPath, "mpc binary path")
	fs.StringVar(&cfg.SudoPath, "sudo-path", cfg.SudoPath, "sudo binary path")
	fs.StringVar(&cfg.SystemctlPath, "systemctl-path", cfg.SystemctlPath, "systemctl binary path")
	fs.StringVar(&cfg.RebootPath, "reboot-path", cfg.RebootPath, "reboot binary path")
	fs.DurationVar(&cfg.CommandTimeout, "command-timeout", cfg.CommandTimeout, "command timeout")
	if err := fs.Parse(args); err != nil {
		return Config{}, err
	}

	if cfg.AgentName == "" {
		return Config{}, fmt.Errorf("agent name is required")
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
		case "agent_name":
			cfg.AgentName = value
		case "auth_token":
			cfg.AuthToken = value
		case "mpd_host":
			cfg.MPDHost = value
		case "mpd_port":
			cfg.MPDPort = parseInt(value, cfg.MPDPort)
		case "mpc_path":
			cfg.MPCPath = value
		case "sudo_path":
			cfg.SudoPath = value
		case "systemctl_path":
			cfg.SystemctlPath = value
		case "reboot_path":
			cfg.RebootPath = value
		case "command_timeout":
			cfg.CommandTimeout = parseDuration(value, cfg.CommandTimeout)
		}
	}
}

func env(key, fallback string) string {
	if value := os.Getenv(key); value != "" {
		return value
	}
	return fallback
}

func envInt(key string, fallback int) int {
	return parseInt(os.Getenv(key), fallback)
}

func parseInt(value string, fallback int) int {
	if value == "" {
		return fallback
	}
	parsed, err := strconv.Atoi(value)
	if err != nil {
		return fallback
	}
	return parsed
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
