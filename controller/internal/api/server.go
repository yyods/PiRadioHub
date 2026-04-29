package api

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"strconv"
	"strings"

	"github.com/piradiohub/piradiohub/controller/internal/agentclient"
	"github.com/piradiohub/piradiohub/controller/internal/db"
	statusbus "github.com/piradiohub/piradiohub/controller/internal/status"
)

type Store interface {
	ListDevices(rctx context.Context) ([]db.Device, error)
	GetDevice(rctx context.Context, id int64) (db.Device, error)
	CreateDevice(rctx context.Context, device db.Device) (db.Device, error)
	UpdateDevice(rctx context.Context, id int64, device db.Device) (db.Device, error)
	DeleteDevice(rctx context.Context, id int64) error
	ReorderDevices(rctx context.Context, ids []int64) error
	ListStations(rctx context.Context) ([]db.Station, error)
	GetStation(rctx context.Context, id int64) (db.Station, error)
	CreateStation(rctx context.Context, station db.Station) (db.Station, error)
	UpdateStation(rctx context.Context, id int64, station db.Station) (db.Station, error)
	DeleteStation(rctx context.Context, id int64) error
	ReorderStations(rctx context.Context, ids []int64) error
	SetDeviceLastStation(rctx context.Context, deviceID, stationID int64) error
	SetDevicePlaybackIntent(rctx context.Context, deviceID, stationID int64) error
	SetDeviceDesiredState(rctx context.Context, deviceID int64, desiredState string) error
	SetDevicePreferredVolume(rctx context.Context, deviceID int64, volume int) error
	CreateCommand(rctx context.Context, deviceID *int64, command string, target db.CommandTarget) (db.CommandLog, error)
	FinishCommand(rctx context.Context, id int64, status, message string) (db.CommandLog, error)
	ListRecentCommands(rctx context.Context, limit int) ([]db.CommandLog, error)
	UpsertStatus(rctx context.Context, status db.DeviceStatus) error
	LogCommand(rctx context.Context, deviceID *int64, command, status, message string) error
}

type Options struct {
	Store       Store
	Logger      *slog.Logger
	AuthToken   string
	AgentClient *agentclient.Client
	Events      *statusbus.Broker
}

type Server struct {
	store       Store
	logger      *slog.Logger
	authToken   string
	agentClient *agentclient.Client
	events      *statusbus.Broker
}

func NewServer(options Options) *Server {
	return &Server{
		store:       options.Store,
		logger:      options.Logger,
		authToken:   options.AuthToken,
		agentClient: options.AgentClient,
		events:      options.Events,
	}
}

func (s *Server) Routes() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /health", s.handleHealth)
	mux.HandleFunc("GET /api/v1/events", s.handleEvents)
	mux.HandleFunc("GET /api/v1/devices", s.handleDevices)
	mux.HandleFunc("POST /api/v1/devices", s.handleDevices)
	mux.HandleFunc("PUT /api/v1/devices/order", s.handleDeviceOrder)
	mux.HandleFunc("PUT /api/v1/devices/{deviceID}", s.handleDeviceItem)
	mux.HandleFunc("DELETE /api/v1/devices/{deviceID}", s.handleDeviceItem)
	mux.HandleFunc("GET /api/v1/devices/{deviceID}/status", s.handleDeviceStatus)
	mux.HandleFunc("POST /api/v1/devices/{deviceID}/play", s.handlePlay)
	mux.HandleFunc("POST /api/v1/devices/{deviceID}/stop", s.handleDeviceCommand("/mpd/stop", "stop"))
	mux.HandleFunc("POST /api/v1/devices/{deviceID}/pause", s.handleDeviceCommand("/mpd/pause", "pause"))
	mux.HandleFunc("POST /api/v1/devices/{deviceID}/resume", s.handleDeviceCommand("/mpd/resume", "resume"))
	mux.HandleFunc("POST /api/v1/devices/{deviceID}/restart-stream", s.handleDeviceCommand("/mpd/restart-stream", "restart_stream"))
	mux.HandleFunc("POST /api/v1/devices/{deviceID}/restart-mpd", s.handleDeviceCommand("/mpd/restart", "restart_mpd"))
	mux.HandleFunc("POST /api/v1/devices/{deviceID}/reboot", s.handleDeviceCommand("/system/reboot", "reboot"))
	mux.HandleFunc("POST /api/v1/devices/{deviceID}/volume", s.handleVolume)
	mux.HandleFunc("GET /api/v1/commands", s.handleCommands)
	mux.HandleFunc("GET /api/v1/stations", s.handleStations)
	mux.HandleFunc("POST /api/v1/stations", s.handleStations)
	mux.HandleFunc("PUT /api/v1/stations/order", s.handleStationOrder)
	mux.HandleFunc("PUT /api/v1/stations/{stationID}", s.handleStationItem)
	mux.HandleFunc("DELETE /api/v1/stations/{stationID}", s.handleStationItem)
	mux.HandleFunc("POST /api/v1/stations/{stationID}/validate", s.handleValidateStation)
	mux.HandleFunc("POST /api/v1/group/stop-all", s.handleStopAll)
	return s.auth(mux)
}

func (s *Server) handleHealth(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]string{"status": "ok", "service": "piradiohub-controller"})
}

func (s *Server) handleEvents(w http.ResponseWriter, r *http.Request) {
	flusher, ok := w.(http.Flusher)
	if !ok {
		writeError(w, http.StatusInternalServerError, "streaming is not supported")
		return
	}
	if s.events == nil {
		writeError(w, http.StatusServiceUnavailable, "events are not configured")
		return
	}

	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("Cache-Control", "no-cache")
	w.Header().Set("Connection", "keep-alive")

	devices, err := s.store.ListDevices(r.Context())
	if err != nil {
		writeSSE(w, "error", map[string]string{"error": err.Error()})
		flusher.Flush()
		return
	}
	writeSSE(w, "devices", devices)
	flusher.Flush()

	events, unsubscribe := s.events.Subscribe()
	defer unsubscribe()
	for {
		select {
		case <-r.Context().Done():
			return
		case data, ok := <-events:
			if !ok {
				return
			}
			writeSSEData(w, "devices", data)
			flusher.Flush()
		}
	}
}

func (s *Server) handleDevices(w http.ResponseWriter, r *http.Request) {
	switch r.Method {
	case http.MethodGet:
		devices, err := s.store.ListDevices(r.Context())
		respond(w, devices, err)
	case http.MethodPost:
		var device db.Device
		if err := json.NewDecoder(r.Body).Decode(&device); err != nil {
			writeError(w, http.StatusBadRequest, "invalid JSON")
			return
		}
		if strings.TrimSpace(device.Name) == "" || strings.TrimSpace(device.Host) == "" {
			writeError(w, http.StatusBadRequest, "name and host are required")
			return
		}
		created, err := s.store.CreateDevice(r.Context(), device)
		respondCreated(w, created, err)
	default:
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
	}
}

func (s *Server) handleStations(w http.ResponseWriter, r *http.Request) {
	switch r.Method {
	case http.MethodGet:
		stations, err := s.store.ListStations(r.Context())
		respond(w, stations, err)
	case http.MethodPost:
		var station db.Station
		if err := json.NewDecoder(r.Body).Decode(&station); err != nil {
			writeError(w, http.StatusBadRequest, "invalid JSON")
			return
		}
		if strings.TrimSpace(station.Name) == "" || strings.TrimSpace(station.URL) == "" {
			writeError(w, http.StatusBadRequest, "name and url are required")
			return
		}
		if !s.validateStationForWrite(w, r, &station) {
			return
		}
		created, err := s.store.CreateStation(r.Context(), station)
		respondCreated(w, created, err)
	default:
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
	}
}

func (s *Server) handleDeviceItem(w http.ResponseWriter, r *http.Request) {
	id, ok := int64PathValue(w, r, "deviceID")
	if !ok {
		return
	}
	switch r.Method {
	case http.MethodPut:
		var device db.Device
		if err := json.NewDecoder(r.Body).Decode(&device); err != nil {
			writeError(w, http.StatusBadRequest, "invalid JSON")
			return
		}
		if strings.TrimSpace(device.Name) == "" || strings.TrimSpace(device.Host) == "" {
			writeError(w, http.StatusBadRequest, "name and host are required")
			return
		}
		updated, err := s.store.UpdateDevice(r.Context(), id, device)
		respondMaybeNotFound(w, updated, err, "device not found")
	case http.MethodDelete:
		err := s.store.DeleteDevice(r.Context(), id)
		respondDeleted(w, err, "device not found")
	default:
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
	}
}

func (s *Server) handleStationItem(w http.ResponseWriter, r *http.Request) {
	id, ok := int64PathValue(w, r, "stationID")
	if !ok {
		return
	}
	switch r.Method {
	case http.MethodPut:
		var station db.Station
		if err := json.NewDecoder(r.Body).Decode(&station); err != nil {
			writeError(w, http.StatusBadRequest, "invalid JSON")
			return
		}
		if strings.TrimSpace(station.Name) == "" || strings.TrimSpace(station.URL) == "" {
			writeError(w, http.StatusBadRequest, "name and url are required")
			return
		}
		if !s.validateStationForWrite(w, r, &station) {
			return
		}
		updated, err := s.store.UpdateStation(r.Context(), id, station)
		respondMaybeNotFound(w, updated, err, "station not found")
	case http.MethodDelete:
		err := s.store.DeleteStation(r.Context(), id)
		respondDeleted(w, err, "station not found")
	default:
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
	}
}

func (s *Server) handleCommands(w http.ResponseWriter, r *http.Request) {
	limit := 50
	if raw := strings.TrimSpace(r.URL.Query().Get("limit")); raw != "" {
		parsed, err := strconv.Atoi(raw)
		if err != nil {
			writeError(w, http.StatusBadRequest, "limit must be a number")
			return
		}
		limit = parsed
	}
	commands, err := s.store.ListRecentCommands(r.Context(), limit)
	respond(w, commands, err)
}

func (s *Server) handleDeviceOrder(w http.ResponseWriter, r *http.Request) {
	ids, ok := reorderIDsFromRequest(w, r)
	if !ok {
		return
	}
	if err := s.store.ReorderDevices(r.Context(), ids); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{"status": "ordered"})
}

func (s *Server) handleStationOrder(w http.ResponseWriter, r *http.Request) {
	ids, ok := reorderIDsFromRequest(w, r)
	if !ok {
		return
	}
	if err := s.store.ReorderStations(r.Context(), ids); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{"status": "ordered"})
}

func (s *Server) handleDeviceStatus(w http.ResponseWriter, r *http.Request) {
	device, ok := s.deviceFromRequest(w, r)
	if !ok {
		return
	}
	status, err := s.agentClient.GetStatus(r.Context(), device)
	_ = s.store.UpsertStatus(r.Context(), status)
	if err != nil {
		writeJSON(w, http.StatusBadGateway, status)
		return
	}
	writeJSON(w, http.StatusOK, status)
}

func (s *Server) handlePlay(w http.ResponseWriter, r *http.Request) {
	device, ok := s.deviceFromRequest(w, r)
	if !ok {
		return
	}
	var request struct {
		StationID int64 `json:"station_id"`
	}
	if err := json.NewDecoder(r.Body).Decode(&request); err != nil || request.StationID == 0 {
		writeError(w, http.StatusBadRequest, "station_id is required")
		return
	}
	station, err := s.store.GetStation(r.Context(), request.StationID)
	if errors.Is(err, sql.ErrNoRows) {
		writeError(w, http.StatusNotFound, "station not found")
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	if validation := ValidateStationURLSyntax(station.URL); validation != nil {
		writeError(w, http.StatusBadRequest, validation.Error())
		return
	}
	stationID := station.ID
	command, ok := s.createPendingCommand(w, r, device.ID, "play", db.CommandTarget{
		StationID:   &stationID,
		TargetState: "playing",
	})
	if !ok {
		return
	}
	err = s.agentClient.Post(r.Context(), device, "/mpd/play", map[string]string{"url": station.URL})
	if err == nil {
		s.storeOrLog(r.Context(), "persist playback intent", func() error {
			return s.store.SetDevicePlaybackIntent(r.Context(), device.ID, station.ID)
		})
	}
	command = s.finishCommand(r.Context(), command, err)
	s.broadcastDevices(r.Context())
	respondCommand(w, command, err)
}

func (s *Server) handleVolume(w http.ResponseWriter, r *http.Request) {
	device, ok := s.deviceFromRequest(w, r)
	if !ok {
		return
	}
	var request struct {
		Volume int `json:"volume"`
	}
	if err := json.NewDecoder(r.Body).Decode(&request); err != nil || request.Volume < 0 || request.Volume > 100 {
		writeError(w, http.StatusBadRequest, "volume must be 0-100")
		return
	}
	volume := request.Volume
	command, ok := s.createPendingCommand(w, r, device.ID, "volume", db.CommandTarget{
		Volume: &volume,
	})
	if !ok {
		return
	}
	err := s.agentClient.Post(r.Context(), device, "/mpd/volume", request)
	if err == nil {
		s.storeOrLog(r.Context(), "persist preferred volume", func() error {
			return s.store.SetDevicePreferredVolume(r.Context(), device.ID, request.Volume)
		})
	}
	command = s.finishCommand(r.Context(), command, err)
	s.broadcastDevices(r.Context())
	respondCommand(w, command, err)
}

func (s *Server) handleDeviceCommand(path, command string) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		device, ok := s.deviceFromRequest(w, r)
		if !ok {
			return
		}
		targetState := desiredStateForCommand(command)
		pendingCommand, ok := s.createPendingCommand(w, r, device.ID, command, db.CommandTarget{
			TargetState: targetState,
		})
		if !ok {
			return
		}
		err := s.agentClient.Post(r.Context(), device, path, nil)
		if err == nil && targetState != "" {
			s.storeOrLog(r.Context(), "persist desired state", func() error {
				return s.store.SetDeviceDesiredState(r.Context(), device.ID, targetState)
			})
		}
		pendingCommand = s.finishCommand(r.Context(), pendingCommand, err)
		s.broadcastDevices(r.Context())
		respondCommand(w, pendingCommand, err)
	}
}

func (s *Server) handleStopAll(w http.ResponseWriter, r *http.Request) {
	devices, err := s.store.ListDevices(r.Context())
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	results := make([]map[string]any, 0, len(devices))
	for _, device := range devices {
		if !device.Enabled {
			continue
		}
		command, ok := s.createPendingCommand(w, r, device.ID, "stop", db.CommandTarget{
			TargetState: "stopped",
		})
		if !ok {
			return
		}
		err := s.agentClient.Post(r.Context(), device, "/mpd/stop", nil)
		if err == nil {
			s.storeOrLog(r.Context(), "persist desired state", func() error {
				return s.store.SetDeviceDesiredState(r.Context(), device.ID, "stopped")
			})
		}
		command = s.finishCommand(r.Context(), command, err)
		status := "accepted"
		if err != nil {
			status = "failed"
		}
		results = append(results, map[string]any{"command_id": command.ID, "device_id": device.ID, "action": "stop", "status": status})
	}
	s.broadcastDevices(r.Context())
	writeJSON(w, http.StatusAccepted, results)
}

func (s *Server) handleValidateStation(w http.ResponseWriter, r *http.Request) {
	id, ok := int64PathValue(w, r, "stationID")
	if !ok {
		return
	}
	station, err := s.store.GetStation(r.Context(), id)
	if errors.Is(err, sql.ErrNoRows) {
		writeError(w, http.StatusNotFound, "station not found")
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	if !s.validateStationForWrite(w, r, &station) {
		return
	}
	updated, err := s.store.UpdateStation(r.Context(), id, station)
	respondMaybeNotFound(w, updated, err, "station not found")
}

func (s *Server) deviceFromRequest(w http.ResponseWriter, r *http.Request) (db.Device, bool) {
	id, ok := int64PathValue(w, r, "deviceID")
	if !ok {
		return db.Device{}, false
	}
	device, err := s.store.GetDevice(r.Context(), id)
	if errors.Is(err, sql.ErrNoRows) {
		writeError(w, http.StatusNotFound, "device not found")
		return db.Device{}, false
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return db.Device{}, false
	}
	return device, true
}

func int64PathValue(w http.ResponseWriter, r *http.Request, name string) (int64, bool) {
	id, err := strconv.ParseInt(r.PathValue(name), 10, 64)
	if err != nil {
		writeError(w, http.StatusBadRequest, "invalid id")
		return 0, false
	}
	return id, true
}

func reorderIDsFromRequest(w http.ResponseWriter, r *http.Request) ([]int64, bool) {
	var request struct {
		IDs []int64 `json:"ids"`
	}
	if err := json.NewDecoder(r.Body).Decode(&request); err != nil {
		writeError(w, http.StatusBadRequest, "invalid JSON")
		return nil, false
	}
	if len(request.IDs) == 0 {
		writeError(w, http.StatusBadRequest, "ids are required")
		return nil, false
	}
	return request.IDs, true
}

func (s *Server) validateStationForWrite(w http.ResponseWriter, r *http.Request, station *db.Station) bool {
	result, err := ValidateStationURL(r.Context(), station.URL)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return false
	}
	station.ValidationStatus = result.Status
	station.ValidationMessage = result.Message
	station.ContentType = result.ContentType
	station.LastChecked = result.CheckedAt
	return true
}

func (s *Server) createPendingCommand(w http.ResponseWriter, r *http.Request, deviceID int64, command string, target db.CommandTarget) (db.CommandLog, bool) {
	created, err := s.store.CreateCommand(r.Context(), &deviceID, command, target)
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return db.CommandLog{}, false
	}
	s.broadcastDevices(r.Context())
	return created, true
}

func (s *Server) finishCommand(ctx context.Context, command db.CommandLog, commandErr error) db.CommandLog {
	status := "accepted"
	message := ""
	if commandErr != nil {
		status = "failed"
		message = commandErr.Error()
	}
	finished, err := s.store.FinishCommand(ctx, command.ID, status, message)
	if err != nil {
		if s.logger != nil {
			s.logger.Error("finish command", "command_id", command.ID, "error", err)
		}
		return command
	}
	return finished
}

func (s *Server) storeOrLog(ctx context.Context, operation string, fn func() error) {
	if err := fn(); err != nil && s.logger != nil {
		s.logger.Error(operation, "error", err)
	}
}

func (s *Server) broadcastDevices(ctx context.Context) {
	if s.events == nil {
		return
	}
	devices, err := s.store.ListDevices(ctx)
	if err != nil {
		if s.logger != nil {
			s.logger.Warn("broadcast devices", "error", err)
		}
		return
	}
	s.events.BroadcastJSON(devices)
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

func respond(w http.ResponseWriter, value any, err error) {
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, value)
}

func respondCreated(w http.ResponseWriter, value any, err error) {
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusCreated, value)
}

func respondMaybeNotFound(w http.ResponseWriter, value any, err error, notFoundMessage string) {
	if errors.Is(err, sql.ErrNoRows) {
		writeError(w, http.StatusNotFound, notFoundMessage)
		return
	}
	respond(w, value, err)
}

func respondDeleted(w http.ResponseWriter, err error, notFoundMessage string) {
	if errors.Is(err, sql.ErrNoRows) {
		writeError(w, http.StatusNotFound, notFoundMessage)
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{"status": "deleted"})
}

func respondCommand(w http.ResponseWriter, command db.CommandLog, err error) {
	status := http.StatusAccepted
	body := map[string]any{
		"command_id": command.ID,
		"device_id":  command.DeviceID,
		"action":     command.Command,
		"status":     "accepted",
	}
	if err != nil {
		status = http.StatusBadGateway
		body["status"] = "failed"
		body["message"] = err.Error()
	}
	writeJSON(w, status, body)
}

func desiredStateForCommand(command string) string {
	switch command {
	case "stop":
		return "stopped"
	case "pause":
		return "paused"
	case "resume", "restart_stream":
		return "playing"
	case "restart_mpd", "reboot":
		return "recovering"
	default:
		return ""
	}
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
	writeSSEData(w, event, data)
}

func writeSSEData(w http.ResponseWriter, event string, data []byte) {
	_, _ = w.Write([]byte("event: " + event + "\n"))
	_, _ = w.Write([]byte("data: " + string(data) + "\n\n"))
}
