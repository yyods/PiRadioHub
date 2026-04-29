package api

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/piradiohub/piradiohub/controller/internal/agentclient"
	"github.com/piradiohub/piradiohub/controller/internal/db"
	"github.com/piradiohub/piradiohub/controller/internal/status"
)

func TestPlayStopPersistsIntentAndCommandIDs(t *testing.T) {
	ctx := context.Background()
	store := newTestStore(t)

	agent := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/mpd/play", "/mpd/stop":
			w.WriteHeader(http.StatusAccepted)
			_, _ = w.Write([]byte(`{"status":"accepted"}`))
		case "/mpd/status":
			w.Header().Set("Content-Type", "application/json")
			_, _ = w.Write([]byte(`{"mpd_online":true,"state":"stopped","volume":42}`))
		case "/health":
			w.Header().Set("Content-Type", "application/json")
			_, _ = w.Write([]byte(`{"status":"ok","agent_version":"test","hostname":"agent-1","uptime_seconds":99,"disk_free_bytes":1024,"disk_total_bytes":2048}`))
		default:
			http.NotFound(w, r)
		}
	}))
	defer agent.Close()

	host, port := agentHostPort(t, agent.URL)
	device, err := store.CreateDevice(ctx, db.Device{Name: "Workshop", Host: host, AgentPort: port, MPDPort: 6600})
	if err != nil {
		t.Fatal(err)
	}
	station, err := store.CreateStation(ctx, db.Station{Name: "Test Stream", URL: "http://example.com/live", ValidationStatus: "ok"})
	if err != nil {
		t.Fatal(err)
	}

	server := httptest.NewServer(NewServer(Options{
		Store:       store,
		AgentClient: agentclient.New("", 2*time.Second),
		Events:      status.NewBroker(),
	}).Routes())
	defer server.Close()

	playBody := bytes.NewBufferString(`{"station_id":` + strconv.FormatInt(station.ID, 10) + `}`)
	playResp := postJSON(t, server.URL+"/api/v1/devices/"+strconv.FormatInt(device.ID, 10)+"/play", playBody)
	if playResp["command_id"] == nil {
		t.Fatalf("play response did not include command_id: %#v", playResp)
	}

	devices := getDevices(t, server.URL)
	if devices[0].DesiredState != "playing" {
		t.Fatalf("desired state after play = %q", devices[0].DesiredState)
	}
	if devices[0].LastStationID == nil || *devices[0].LastStationID != station.ID {
		t.Fatalf("last station after play = %#v", devices[0].LastStationID)
	}
	if devices[0].DesiredStationID == nil || *devices[0].DesiredStationID != station.ID {
		t.Fatalf("desired station after play = %#v", devices[0].DesiredStationID)
	}

	stopResp := postJSON(t, server.URL+"/api/v1/devices/"+strconv.FormatInt(device.ID, 10)+"/stop", nil)
	if stopResp["command_id"] == nil {
		t.Fatalf("stop response did not include command_id: %#v", stopResp)
	}

	devices = getDevices(t, server.URL)
	if devices[0].DesiredState != "stopped" {
		t.Fatalf("desired state after stop = %q", devices[0].DesiredState)
	}
	if devices[0].LastStationID == nil || *devices[0].LastStationID != station.ID {
		t.Fatalf("last station should persist after stop, got %#v", devices[0].LastStationID)
	}

	var commands []db.CommandLog
	getJSON(t, server.URL+"/api/v1/commands?limit=2", &commands)
	if len(commands) != 2 {
		t.Fatalf("commands length = %d", len(commands))
	}
	if commands[0].Status != "accepted" || commands[1].Status != "accepted" {
		t.Fatalf("unexpected command statuses: %#v", commands)
	}
}

func TestEventsEndpointEmitsInitialDevices(t *testing.T) {
	ctx := context.Background()
	store := newTestStore(t)
	if _, err := store.CreateDevice(ctx, db.Device{Name: "Workshop", Host: "127.0.0.1", AgentPort: 8081, MPDPort: 6600}); err != nil {
		t.Fatal(err)
	}

	server := httptest.NewServer(NewServer(Options{
		Store:       store,
		AgentClient: agentclient.New("", 2*time.Second),
		Events:      status.NewBroker(),
	}).Routes())
	defer server.Close()

	req, err := http.NewRequest(http.MethodGet, server.URL+"/api/v1/events", nil)
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	req = req.WithContext(ctx)
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()

	scanner := bufio.NewScanner(resp.Body)
	lines := []string{}
	for scanner.Scan() {
		line := scanner.Text()
		lines = append(lines, line)
		if line == "" {
			break
		}
	}
	joined := strings.Join(lines, "\n")
	if !strings.Contains(joined, "event: devices") || !strings.Contains(joined, "Workshop") {
		t.Fatalf("initial SSE event missing devices payload: %q", joined)
	}
}

func TestValidateStationURL(t *testing.T) {
	stream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "audio/mpeg")
		w.WriteHeader(http.StatusOK)
	}))
	defer stream.Close()

	result, err := ValidateStationURL(context.Background(), stream.URL+"/live")
	if err != nil {
		t.Fatal(err)
	}
	if result.Status != "ok" || result.ContentType != "audio/mpeg" {
		t.Fatalf("unexpected validation result: %#v", result)
	}
	if err := ValidateStationURLSyntax("file:///tmp/stream"); err == nil {
		t.Fatal("expected non-http URL to fail validation")
	}
}

func newTestStore(t *testing.T) *db.Store {
	t.Helper()
	store, err := db.Open(context.Background(), filepath.Join(t.TempDir(), "test.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		_ = store.Close()
	})
	if err := store.Migrate(context.Background(), filepath.Join("..", "..", "migrations")); err != nil {
		t.Fatal(err)
	}
	return store
}

func agentHostPort(t *testing.T, raw string) (string, int) {
	t.Helper()
	parsed, err := url.Parse(raw)
	if err != nil {
		t.Fatal(err)
	}
	host, portText, err := net.SplitHostPort(parsed.Host)
	if err != nil {
		t.Fatal(err)
	}
	port, err := strconv.Atoi(portText)
	if err != nil {
		t.Fatal(err)
	}
	return host, port
}

func postJSON(t *testing.T, raw string, body *bytes.Buffer) map[string]any {
	t.Helper()
	if body == nil {
		body = bytes.NewBuffer(nil)
	}
	resp, err := http.Post(raw, "application/json", body)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		t.Fatalf("POST %s returned %s", raw, resp.Status)
	}
	var decoded map[string]any
	if err := json.NewDecoder(resp.Body).Decode(&decoded); err != nil {
		t.Fatal(err)
	}
	return decoded
}

func getDevices(t *testing.T, baseURL string) []db.Device {
	t.Helper()
	var devices []db.Device
	getJSON(t, baseURL+"/api/v1/devices", &devices)
	return devices
}

func getJSON(t *testing.T, raw string, out any) {
	t.Helper()
	resp, err := http.Get(raw)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		t.Fatalf("GET %s returned %s", raw, resp.Status)
	}
	if err := json.NewDecoder(resp.Body).Decode(out); err != nil {
		t.Fatal(err)
	}
}
