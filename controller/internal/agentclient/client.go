package agentclient

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"strings"
	"time"

	"github.com/piradiohub/piradiohub/controller/internal/db"
)

type Client struct {
	token      string
	http       *http.Client
	streamHTTP *http.Client
}

func New(token string, timeout time.Duration) *Client {
	return &Client{
		token:      token,
		http:       &http.Client{Timeout: timeout},
		streamHTTP: &http.Client{},
	}
}

type statusResponse struct {
	MPDOnline    bool   `json:"mpd_online"`
	State        string `json:"state"`
	Current      string `json:"current"`
	CurrentURL   string `json:"current_url"`
	CurrentTitle string `json:"current_title"`
	Volume       *int   `json:"volume"`
	ErrorMessage string `json:"error_message"`
}

type healthResponse struct {
	AgentVersion   string `json:"agent_version"`
	Hostname       string `json:"hostname"`
	MPDOnline      bool   `json:"mpd_online"`
	MPDState       string `json:"mpd_state"`
	MPDError       string `json:"mpd_error"`
	UptimeSeconds  *int64 `json:"uptime_seconds"`
	DiskFreeBytes  *int64 `json:"disk_free_bytes"`
	DiskTotalBytes *int64 `json:"disk_total_bytes"`
}

func (c *Client) GetStatus(ctx context.Context, device db.Device) (db.DeviceStatus, error) {
	var response statusResponse
	if err := c.do(ctx, http.MethodGet, device, "/mpd/status", nil, &response); err != nil {
		message := err.Error()
		return db.DeviceStatus{
			DeviceID:     device.ID,
			Online:       false,
			AgentOnline:  false,
			MPDOnline:    false,
			ErrorMessage: &message,
			LastChecked:  time.Now().UTC().Format(time.RFC3339),
		}, err
	}
	var health healthResponse
	_ = c.do(ctx, http.MethodGet, device, "/health", nil, &health)
	return deviceStatusFromResponse(device, response, &health), nil
}

func (c *Client) StreamStatus(ctx context.Context, device db.Device, onStatus func(db.DeviceStatus)) error {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, fmt.Sprintf("http://%s:%d/mpd/events", device.Host, device.AgentPort), nil)
	if err != nil {
		return err
	}
	req.Header.Set("Accept", "text/event-stream")
	if c.token != "" {
		req.Header.Set("Authorization", "Bearer "+c.token)
	}

	resp, err := c.streamHTTP.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return fmt.Errorf("agent event stream returned %s", resp.Status)
	}

	scanner := bufio.NewScanner(resp.Body)
	scanner.Buffer(make([]byte, 0, 64*1024), 1024*1024)
	eventName := ""
	var data strings.Builder
	dispatch := func() error {
		if eventName != "status" || data.Len() == 0 {
			eventName = ""
			data.Reset()
			return nil
		}
		var response statusResponse
		if err := json.Unmarshal([]byte(data.String()), &response); err != nil {
			return err
		}
		onStatus(deviceStatusFromResponse(device, response, nil))
		eventName = ""
		data.Reset()
		return nil
	}

	for scanner.Scan() {
		line := scanner.Text()
		if line == "" {
			if err := dispatch(); err != nil {
				return err
			}
			continue
		}
		if strings.HasPrefix(line, ":") {
			continue
		}
		if value, ok := strings.CutPrefix(line, "event:"); ok {
			eventName = strings.TrimSpace(value)
			continue
		}
		if value, ok := strings.CutPrefix(line, "data:"); ok {
			if data.Len() > 0 {
				data.WriteByte('\n')
			}
			data.WriteString(strings.TrimSpace(value))
		}
	}
	if err := scanner.Err(); err != nil {
		return err
	}
	return dispatch()
}

func deviceStatusFromResponse(device db.Device, response statusResponse, health *healthResponse) db.DeviceStatus {
	status := db.DeviceStatus{
		DeviceID:       device.ID,
		Online:         true,
		AgentOnline:    true,
		MPDOnline:      response.MPDOnline,
		MPDState:       response.State,
		CurrentStation: response.Current,
		CurrentURL:     response.CurrentURL,
		CurrentTitle:   response.CurrentTitle,
		Volume:         response.Volume,
		LastChecked:    time.Now().UTC().Format(time.RFC3339),
	}
	if health != nil {
		status.AgentVersion = health.AgentVersion
		status.AgentHostname = health.Hostname
		status.UptimeSeconds = health.UptimeSeconds
		status.DiskFreeBytes = health.DiskFreeBytes
		status.DiskTotalBytes = health.DiskTotalBytes
		if !health.MPDOnline && response.ErrorMessage == "" && health.MPDError != "" {
			status.MPDOnline = false
			status.MPDState = "error"
			status.ErrorMessage = &health.MPDError
		}
	}
	return status
}

func (c *Client) Post(ctx context.Context, device db.Device, path string, payload any) error {
	return c.do(ctx, http.MethodPost, device, path, payload, nil)
}

func (c *Client) do(ctx context.Context, method string, device db.Device, path string, payload any, out any) error {
	body := bytes.NewReader(nil)
	if payload != nil {
		data, err := json.Marshal(payload)
		if err != nil {
			return err
		}
		body = bytes.NewReader(data)
	}

	req, err := http.NewRequestWithContext(ctx, method, fmt.Sprintf("http://%s:%d%s", device.Host, device.AgentPort, path), body)
	if err != nil {
		return err
	}
	req.Header.Set("Accept", "application/json")
	if payload != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	if c.token != "" {
		req.Header.Set("Authorization", "Bearer "+c.token)
	}

	resp, err := c.http.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()

	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return fmt.Errorf("agent returned %s", resp.Status)
	}
	if out != nil {
		return json.NewDecoder(resp.Body).Decode(out)
	}
	return nil
}
