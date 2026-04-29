package mpd

import (
	"context"
	"errors"
	"fmt"
	"net/url"
	"os/exec"
	"strconv"
	"strings"
	"time"
)

type Client struct {
	mpcPath string
	timeout time.Duration
}

type Status struct {
	MPDOnline    bool    `json:"mpd_online"`
	State        string  `json:"state"`
	Current      string  `json:"current,omitempty"`
	CurrentURL   string  `json:"current_url,omitempty"`
	CurrentTitle string  `json:"current_title,omitempty"`
	Volume       *int    `json:"volume,omitempty"`
	ErrorMessage *string `json:"error_message,omitempty"`
}

func NewClient(mpcPath string, timeout time.Duration) *Client {
	return &Client{mpcPath: mpcPath, timeout: timeout}
}

func (c *Client) Status(ctx context.Context) (Status, error) {
	output, err := c.run(ctx, "status")
	if err != nil {
		message := err.Error()
		return Status{MPDOnline: false, State: "error", ErrorMessage: &message}, err
	}

	status := parseStatusOutput(output)
	if currentOutput, err := c.run(ctx, "-f", "%title%\t%name%\t%file%", "current"); err == nil {
		enrichStatusFromCurrentOutput(&status, currentOutput)
	}
	return status, nil
}

func parseStatusOutput(output string) Status {
	status := Status{MPDOnline: true, State: "stopped"}
	lines := strings.Split(strings.TrimSpace(output), "\n")
	if len(lines) > 0 && !strings.Contains(lines[0], "volume:") {
		status.Current = strings.TrimSpace(lines[0])
	}
	for _, line := range lines {
		if strings.Contains(line, "[playing]") {
			status.State = "play"
		}
		if strings.Contains(line, "[paused]") {
			status.State = "pause"
		}
		if volume, ok := parseVolume(line); ok {
			status.Volume = &volume
		}
	}
	return status
}

func parseVolume(line string) (int, bool) {
	index := strings.Index(line, "volume:")
	if index < 0 {
		return 0, false
	}

	fields := strings.Fields(strings.TrimSpace(line[index+len("volume:"):]))
	if len(fields) == 0 {
		return 0, false
	}

	volumeText := strings.TrimSuffix(fields[0], "%")
	volume, err := strconv.Atoi(volumeText)
	if err != nil {
		return 0, false
	}
	return volume, true
}

func enrichStatusFromCurrentOutput(status *Status, output string) {
	fields := strings.SplitN(strings.TrimRight(output, "\r\n"), "\t", 3)
	if len(fields) != 3 {
		return
	}

	title := strings.TrimSpace(fields[0])
	name := strings.TrimSpace(fields[1])
	streamURL := strings.TrimSpace(fields[2])
	if title != "" {
		status.CurrentTitle = title
	}
	if name != "" {
		status.Current = name
	}
	if streamURL != "" {
		status.CurrentURL = streamURL
	}
}

func (c *Client) Play(ctx context.Context, streamURL string) error {
	if err := ValidateStreamURL(streamURL); err != nil {
		return err
	}
	if _, err := c.run(ctx, "clear"); err != nil {
		return err
	}
	if _, err := c.run(ctx, "add", streamURL); err != nil {
		return err
	}
	_, err := c.run(ctx, "play")
	return err
}

func (c *Client) Stop(ctx context.Context) error {
	_, err := c.run(ctx, "stop")
	return err
}

func (c *Client) Pause(ctx context.Context) error {
	_, err := c.run(ctx, "pause")
	return err
}

func (c *Client) Resume(ctx context.Context) error {
	_, err := c.run(ctx, "play")
	return err
}

func (c *Client) SetVolume(ctx context.Context, volume int) error {
	if volume < 0 || volume > 100 {
		return fmt.Errorf("volume must be 0-100")
	}
	_, err := c.run(ctx, "volume", strconv.Itoa(volume))
	return err
}

func (c *Client) RestartStream(ctx context.Context) error {
	if _, err := c.run(ctx, "stop"); err != nil {
		return err
	}
	_, err := c.run(ctx, "play")
	return err
}

func (c *Client) Idle(ctx context.Context, subsystems ...string) ([]string, error) {
	args := append([]string{"idle"}, subsystems...)
	command := exec.CommandContext(ctx, c.mpcPath, args...)
	output, err := command.CombinedOutput()
	if ctx.Err() != nil {
		return nil, ctx.Err()
	}
	if err != nil {
		return nil, fmt.Errorf("mpc %s: %w: %s", strings.Join(args, " "), err, strings.TrimSpace(string(output)))
	}

	events := []string{}
	for _, line := range strings.Split(strings.TrimSpace(string(output)), "\n") {
		event := strings.TrimSpace(line)
		if event != "" {
			events = append(events, event)
		}
	}
	return events, nil
}

func ValidateStreamURL(raw string) error {
	if strings.TrimSpace(raw) == "" {
		return errors.New("stream URL is required")
	}
	parsed, err := url.Parse(raw)
	if err != nil {
		return err
	}
	if parsed.Scheme != "http" && parsed.Scheme != "https" {
		return fmt.Errorf("unsupported stream URL scheme")
	}
	if parsed.Host == "" {
		return fmt.Errorf("stream URL host is required")
	}
	if strings.ContainsAny(raw, "\x00\r\n") {
		return fmt.Errorf("stream URL contains invalid characters")
	}
	return nil
}

func (c *Client) run(ctx context.Context, args ...string) (string, error) {
	runCtx, cancel := context.WithTimeout(ctx, c.timeout)
	defer cancel()

	command := exec.CommandContext(runCtx, c.mpcPath, args...)
	output, err := command.CombinedOutput()
	if err != nil {
		return string(output), fmt.Errorf("mpc %s: %w: %s", strings.Join(args, " "), err, strings.TrimSpace(string(output)))
	}
	return string(output), nil
}
