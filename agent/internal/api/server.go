package api

import (
	"context"
	"encoding/json"
	"log/slog"
	"net/http"
	"os"
	"runtime"
	"strconv"
	"strings"
	"syscall"
	"time"

	"github.com/piradiohub/piradiohub/agent/internal/mpd"
	"github.com/piradiohub/piradiohub/agent/internal/system"
)

type Options struct {
	Logger    *slog.Logger
	AuthToken string
	MPD       *mpd.Client
	System    *system.Controller
	Version   string
	AgentName string
	MPDHost   string
	MPDPort   int
}

type Server struct {
	logger    *slog.Logger
	authToken string
	mpd       *mpd.Client
	system    *system.Controller
	version   string
	agentName string
	mpdHost   string
	mpdPort   int
}

func NewServer(options Options) *Server {
	return &Server{
		logger:    options.Logger,
		authToken: options.AuthToken,
		mpd:       options.MPD,
		system:    options.System,
		version:   options.Version,
		agentName: options.AgentName,
		mpdHost:   options.MPDHost,
		mpdPort:   options.MPDPort,
	}
}

func (s *Server) Routes() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /health", s.handleHealth)
	mux.HandleFunc("GET /mpd/status", s.handleStatus)
	mux.HandleFunc("GET /mpd/events", s.handleEvents)
	mux.HandleFunc("POST /mpd/play", s.handlePlay)
	mux.HandleFunc("POST /mpd/stop", s.handleMPDCommand("stop", s.mpd.Stop))
	mux.HandleFunc("POST /mpd/pause", s.handleMPDCommand("pause", s.mpd.Pause))
	mux.HandleFunc("POST /mpd/resume", s.handleMPDCommand("resume", s.mpd.Resume))
	mux.HandleFunc("POST /mpd/restart-stream", s.handleMPDCommand("restart_stream", s.mpd.RestartStream))
	mux.HandleFunc("POST /mpd/volume", s.handleVolume)
	mux.HandleFunc("POST /mpd/restart", s.handleSystemCommand("restart_mpd", s.system.RestartMPD))
	mux.HandleFunc("POST /system/reboot", s.handleSystemCommand("reboot", s.system.Reboot))
	return s.auth(mux)
}

func (s *Server) handleHealth(w http.ResponseWriter, _ *http.Request) {
	hostname, _ := os.Hostname()
	mpdStatus, mpdErr := s.mpd.Status(context.Background())
	var mpdError string
	if mpdErr != nil {
		mpdError = mpdErr.Error()
	}
	diskFree, diskTotal := diskUsage("/")
	uptimeSeconds := uptime()
	writeJSON(w, http.StatusOK, map[string]any{
		"status":           "ok",
		"hostname":         hostname,
		"agent_name":       s.agentName,
		"agent_version":    s.version,
		"goos":             runtime.GOOS,
		"goarch":           runtime.GOARCH,
		"mpd_host":         s.mpdHost,
		"mpd_port":         s.mpdPort,
		"mpd_online":       mpdStatus.MPDOnline,
		"mpd_state":        mpdStatus.State,
		"mpd_error":        mpdError,
		"uptime_seconds":   uptimeSeconds,
		"disk_free_bytes":  diskFree,
		"disk_total_bytes": diskTotal,
	})
}

func (s *Server) handleStatus(w http.ResponseWriter, r *http.Request) {
	status, err := s.mpd.Status(r.Context())
	if err != nil {
		writeJSON(w, http.StatusBadGateway, status)
		return
	}
	writeJSON(w, http.StatusOK, status)
}

func (s *Server) handleEvents(w http.ResponseWriter, r *http.Request) {
	flusher, ok := w.(http.Flusher)
	if !ok {
		writeError(w, http.StatusInternalServerError, "streaming is not supported")
		return
	}

	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("Cache-Control", "no-cache")
	w.Header().Set("Connection", "keep-alive")

	writeStatusEvent := func() {
		status, err := s.mpd.Status(r.Context())
		if err != nil && status.ErrorMessage == nil {
			message := err.Error()
			status.ErrorMessage = &message
		}
		writeSSE(w, "status", status)
		flusher.Flush()
	}

	writeStatusEvent()
	for {
		events, err := s.mpd.Idle(r.Context(), "player", "mixer", "playlist", "options")
		if r.Context().Err() != nil {
			return
		}
		if err != nil {
			message := err.Error()
			writeSSE(w, "status", mpd.Status{
				MPDOnline:    false,
				State:        "error",
				ErrorMessage: &message,
			})
			flusher.Flush()
			if !sleepWithContext(r.Context(), 2*time.Second) {
				return
			}
			continue
		}
		if len(events) > 0 {
			writeStatusEvent()
		}
	}
}

func (s *Server) handlePlay(w http.ResponseWriter, r *http.Request) {
	var request struct {
		URL string `json:"url"`
	}
	if err := json.NewDecoder(r.Body).Decode(&request); err != nil {
		writeError(w, http.StatusBadRequest, "invalid JSON")
		return
	}
	if err := s.mpd.Play(r.Context(), request.URL); err != nil {
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	writeJSON(w, http.StatusAccepted, map[string]string{"action": "play", "status": "accepted"})
}

func (s *Server) handleVolume(w http.ResponseWriter, r *http.Request) {
	var request struct {
		Volume int `json:"volume"`
	}
	if err := json.NewDecoder(r.Body).Decode(&request); err != nil || request.Volume < 0 || request.Volume > 100 {
		writeError(w, http.StatusBadRequest, "volume must be 0-100")
		return
	}
	if err := s.mpd.SetVolume(r.Context(), request.Volume); err != nil {
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	writeJSON(w, http.StatusAccepted, map[string]string{"action": "volume", "status": "accepted"})
}

func (s *Server) handleMPDCommand(action string, fn func(rctx context.Context) error) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if err := fn(r.Context()); err != nil {
			writeError(w, http.StatusBadGateway, err.Error())
			return
		}
		writeJSON(w, http.StatusAccepted, map[string]string{"action": action, "status": "accepted"})
	}
}

func (s *Server) handleSystemCommand(action string, fn func(rctx context.Context) error) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if err := fn(r.Context()); err != nil {
			writeError(w, http.StatusBadGateway, err.Error())
			return
		}
		writeJSON(w, http.StatusAccepted, map[string]string{"action": action, "status": "accepted"})
	}
}

func (s *Server) auth(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if s.authToken == "" || r.URL.Path == "/health" {
			next.ServeHTTP(w, r)
			return
		}
		token := strings.TrimPrefix(r.Header.Get("Authorization"), "Bearer ")
		if token == "" {
			token = r.Header.Get("X-PiRadioHub-Token")
		}
		if token != s.authToken {
			writeError(w, http.StatusUnauthorized, "unauthorized")
			return
		}
		next.ServeHTTP(w, r)
	})
}

func writeJSON(w http.ResponseWriter, status int, value any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(value)
}

func writeError(w http.ResponseWriter, status int, message string) {
	writeJSON(w, status, map[string]string{"error": message})
}

func writeSSE(w http.ResponseWriter, event string, value any) {
	data, err := json.Marshal(value)
	if err != nil {
		return
	}
	_, _ = w.Write([]byte("event: " + event + "\n"))
	_, _ = w.Write([]byte("data: " + string(data) + "\n\n"))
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

func uptime() *int64 {
	data, err := os.ReadFile("/proc/uptime")
	if err != nil {
		return nil
	}
	fields := strings.Fields(string(data))
	if len(fields) == 0 {
		return nil
	}
	seconds, err := strconv.ParseFloat(fields[0], 64)
	if err != nil {
		return nil
	}
	value := int64(seconds)
	return &value
}

func diskUsage(path string) (*uint64, *uint64) {
	var stat syscall.Statfs_t
	if err := syscall.Statfs(path, &stat); err != nil {
		return nil, nil
	}
	free := stat.Bavail * uint64(stat.Bsize)
	total := stat.Blocks * uint64(stat.Bsize)
	return &free, &total
}
