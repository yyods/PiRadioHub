package db

import (
	"context"
	"database/sql"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"time"

	_ "modernc.org/sqlite"
)

type Store struct {
	db *sql.DB
}

type Device struct {
	ID                  int64   `json:"id"`
	Name                string  `json:"name"`
	Host                string  `json:"host"`
	AgentPort           int     `json:"agent_port"`
	MPDPort             int     `json:"mpd_port"`
	SortOrder           int     `json:"sort_order"`
	LastStationID       *int64  `json:"last_station_id,omitempty"`
	DesiredState        string  `json:"desired_state,omitempty"`
	DesiredStationID    *int64  `json:"desired_station_id,omitempty"`
	PreferredVolume     *int    `json:"preferred_volume,omitempty"`
	Enabled             bool    `json:"enabled"`
	AutoRecoveryEnabled bool    `json:"auto_recovery_enabled"`
	Status              string  `json:"status,omitempty"`
	CurrentStation      string  `json:"current_station,omitempty"`
	CurrentURL          string  `json:"current_url,omitempty"`
	CurrentTitle        string  `json:"current_title,omitempty"`
	Volume              *int    `json:"volume,omitempty"`
	AgentVersion        string  `json:"agent_version,omitempty"`
	AgentHostname       string  `json:"agent_hostname,omitempty"`
	UptimeSeconds       *int64  `json:"uptime_seconds,omitempty"`
	DiskFreeBytes       *int64  `json:"disk_free_bytes,omitempty"`
	DiskTotalBytes      *int64  `json:"disk_total_bytes,omitempty"`
	PendingCommandID    *int64  `json:"pending_command_id,omitempty"`
	PendingCommand      string  `json:"pending_command,omitempty"`
	ErrorMessage        *string `json:"error_message,omitempty"`
}

type Station struct {
	ID                int64  `json:"id"`
	Name              string `json:"name"`
	URL               string `json:"url"`
	Category          string `json:"category,omitempty"`
	Favorite          bool   `json:"favorite"`
	SortOrder         int    `json:"sort_order"`
	ValidationStatus  string `json:"validation_status,omitempty"`
	ValidationMessage string `json:"validation_message,omitempty"`
	ContentType       string `json:"content_type,omitempty"`
	LastChecked       string `json:"last_checked,omitempty"`
}

type DeviceStatus struct {
	DeviceID       int64   `json:"device_id"`
	Online         bool    `json:"online"`
	AgentOnline    bool    `json:"agent_online"`
	MPDOnline      bool    `json:"mpd_online"`
	MPDState       string  `json:"mpd_state,omitempty"`
	CurrentStation string  `json:"current_station,omitempty"`
	CurrentURL     string  `json:"current_url,omitempty"`
	CurrentTitle   string  `json:"current_title,omitempty"`
	Volume         *int    `json:"volume,omitempty"`
	AgentVersion   string  `json:"agent_version,omitempty"`
	AgentHostname  string  `json:"agent_hostname,omitempty"`
	UptimeSeconds  *int64  `json:"uptime_seconds,omitempty"`
	DiskFreeBytes  *int64  `json:"disk_free_bytes,omitempty"`
	DiskTotalBytes *int64  `json:"disk_total_bytes,omitempty"`
	ErrorMessage   *string `json:"error_message,omitempty"`
	LastChecked    string  `json:"last_checked,omitempty"`
}

type CommandLog struct {
	ID          int64  `json:"id"`
	DeviceID    *int64 `json:"device_id,omitempty"`
	Command     string `json:"command"`
	Status      string `json:"status"`
	Message     string `json:"message,omitempty"`
	StationID   *int64 `json:"station_id,omitempty"`
	Volume      *int   `json:"volume,omitempty"`
	TargetState string `json:"target_state,omitempty"`
	CreatedAt   string `json:"created_at"`
	UpdatedAt   string `json:"updated_at,omitempty"`
	CompletedAt string `json:"completed_at,omitempty"`
}

type CommandTarget struct {
	StationID   *int64
	Volume      *int
	TargetState string
}

func Open(ctx context.Context, path string) (*Store, error) {
	if path != ":memory:" {
		if err := os.MkdirAll(filepath.Dir(path), 0755); err != nil {
			return nil, err
		}
	}
	database, err := sql.Open("sqlite", path)
	if err != nil {
		return nil, err
	}
	database.SetMaxOpenConns(1)
	if err := database.PingContext(ctx); err != nil {
		_ = database.Close()
		return nil, err
	}
	if _, err := database.ExecContext(ctx, `PRAGMA foreign_keys = ON;`); err != nil {
		_ = database.Close()
		return nil, err
	}
	return &Store{db: database}, nil
}

func (s *Store) Close() error {
	return s.db.Close()
}

func (s *Store) Migrate(ctx context.Context, dir string) error {
	if _, err := s.db.ExecContext(ctx, `CREATE TABLE IF NOT EXISTS schema_migrations (version TEXT PRIMARY KEY, applied_at TEXT NOT NULL);`); err != nil {
		return err
	}

	entries, err := os.ReadDir(dir)
	if err != nil {
		return err
	}
	var names []string
	for _, entry := range entries {
		if !entry.IsDir() && filepath.Ext(entry.Name()) == ".sql" {
			names = append(names, entry.Name())
		}
	}
	sort.Strings(names)

	for _, name := range names {
		var count int
		if err := s.db.QueryRowContext(ctx, `SELECT COUNT(1) FROM schema_migrations WHERE version = ?`, name).Scan(&count); err != nil {
			return err
		}
		if count > 0 {
			continue
		}

		sqlBytes, err := os.ReadFile(filepath.Join(dir, name))
		if err != nil {
			return err
		}
		tx, err := s.db.BeginTx(ctx, nil)
		if err != nil {
			return err
		}
		if _, err := tx.ExecContext(ctx, string(sqlBytes)); err != nil {
			_ = tx.Rollback()
			return fmt.Errorf("migration %s: %w", name, err)
		}
		if _, err := tx.ExecContext(ctx, `INSERT INTO schema_migrations (version, applied_at) VALUES (?, ?)`, name, time.Now().UTC().Format(time.RFC3339)); err != nil {
			_ = tx.Rollback()
			return err
		}
		if err := tx.Commit(); err != nil {
			return err
		}
	}
	return nil
}

func (s *Store) ListDevices(ctx context.Context) ([]Device, error) {
	rows, err := s.db.QueryContext(ctx, `
	SELECT d.id, d.name, d.host, d.agent_port, d.mpd_port, d.sort_order,
	       d.last_station_id, d.desired_state, d.desired_station_id, d.preferred_volume,
	       d.enabled, d.auto_recovery_enabled,
	       COALESCE(ds.mpd_state, 'unknown'), COALESCE(ds.current_station, ''), COALESCE(ds.current_url, ''),
	       COALESCE(ds.current_title, ''), ds.volume,
	       COALESCE(ds.agent_version, ''), COALESCE(ds.agent_hostname, ''), ds.uptime_seconds,
	       ds.disk_free_bytes, ds.disk_total_bytes,
	       pc.id, COALESCE(pc.command, ''), ds.error_message
	FROM devices d
	LEFT JOIN device_status ds ON ds.device_id = d.id
	LEFT JOIN command_logs pc ON pc.id = (
		SELECT id FROM command_logs
		WHERE device_id = d.id AND status = 'pending'
		ORDER BY id DESC LIMIT 1
	)
	ORDER BY d.sort_order, d.name`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	devices := []Device{}
	for rows.Next() {
		var device Device
		var enabled, autoRecovery boolInt
		if err := rows.Scan(
			&device.ID, &device.Name, &device.Host, &device.AgentPort, &device.MPDPort, &device.SortOrder,
			&device.LastStationID, &device.DesiredState, &device.DesiredStationID, &device.PreferredVolume,
			&enabled, &autoRecovery,
			&device.Status, &device.CurrentStation, &device.CurrentURL, &device.CurrentTitle, &device.Volume,
			&device.AgentVersion, &device.AgentHostname, &device.UptimeSeconds,
			&device.DiskFreeBytes, &device.DiskTotalBytes,
			&device.PendingCommandID, &device.PendingCommand, &device.ErrorMessage,
		); err != nil {
			return nil, err
		}
		device.Enabled = enabled.Bool()
		device.AutoRecoveryEnabled = autoRecovery.Bool()
		devices = append(devices, device)
	}
	return devices, rows.Err()
}

func (s *Store) GetDevice(ctx context.Context, id int64) (Device, error) {
	var device Device
	var enabled, autoRecovery boolInt
	err := s.db.QueryRowContext(ctx, `
SELECT id, name, host, agent_port, mpd_port, sort_order,
       last_station_id, desired_state, desired_station_id, preferred_volume,
       enabled, auto_recovery_enabled
FROM devices
WHERE id = ?`, id).Scan(
		&device.ID, &device.Name, &device.Host, &device.AgentPort, &device.MPDPort, &device.SortOrder,
		&device.LastStationID, &device.DesiredState, &device.DesiredStationID, &device.PreferredVolume,
		&enabled, &autoRecovery,
	)
	device.Enabled = enabled.Bool()
	device.AutoRecoveryEnabled = autoRecovery.Bool()
	return device, err
}

func (s *Store) CreateDevice(ctx context.Context, device Device) (Device, error) {
	now := time.Now().UTC().Format(time.RFC3339)
	if device.AgentPort == 0 {
		device.AgentPort = 8081
	}
	if device.MPDPort == 0 {
		device.MPDPort = 6600
	}
	result, err := s.db.ExecContext(ctx, `
INSERT INTO devices (name, host, agent_port, mpd_port, sort_order, enabled, auto_recovery_enabled, created_at, updated_at)
VALUES (?, ?, ?, ?, (SELECT COALESCE(MAX(sort_order), 0) + 1 FROM devices), ?, ?, ?, ?)`,
		device.Name, device.Host, device.AgentPort, device.MPDPort, boolToInt(true), boolToInt(device.AutoRecoveryEnabled), now, now)
	if err != nil {
		return Device{}, err
	}
	device.ID, err = result.LastInsertId()
	device.Enabled = true
	return device, err
}

func (s *Store) UpdateDevice(ctx context.Context, id int64, device Device) (Device, error) {
	now := time.Now().UTC().Format(time.RFC3339)
	if device.AgentPort == 0 {
		device.AgentPort = 8081
	}
	if device.MPDPort == 0 {
		device.MPDPort = 6600
	}
	if !device.Enabled {
		device.Enabled = true
	}
	result, err := s.db.ExecContext(ctx, `
UPDATE devices
SET name = ?, host = ?, agent_port = ?, mpd_port = ?, enabled = ?, auto_recovery_enabled = ?, updated_at = ?
WHERE id = ?`,
		device.Name, device.Host, device.AgentPort, device.MPDPort, boolToInt(device.Enabled), boolToInt(device.AutoRecoveryEnabled), now, id)
	if err != nil {
		return Device{}, err
	}
	affected, err := result.RowsAffected()
	if err != nil {
		return Device{}, err
	}
	if affected == 0 {
		return Device{}, sql.ErrNoRows
	}
	return s.GetDevice(ctx, id)
}

func (s *Store) DeleteDevice(ctx context.Context, id int64) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()

	if _, err := tx.ExecContext(ctx, `DELETE FROM device_status WHERE device_id = ?`, id); err != nil {
		return err
	}
	if _, err := tx.ExecContext(ctx, `DELETE FROM sleep_timers WHERE device_id = ?`, id); err != nil {
		return err
	}
	if _, err := tx.ExecContext(ctx, `UPDATE command_logs SET device_id = NULL WHERE device_id = ?`, id); err != nil {
		return err
	}
	result, err := tx.ExecContext(ctx, `DELETE FROM devices WHERE id = ?`, id)
	if err != nil {
		return err
	}
	affected, err := result.RowsAffected()
	if err != nil {
		return err
	}
	if affected == 0 {
		return sql.ErrNoRows
	}
	return tx.Commit()
}

func (s *Store) ListStations(ctx context.Context) ([]Station, error) {
	rows, err := s.db.QueryContext(ctx, `
SELECT id, name, url, COALESCE(category, ''), favorite, sort_order,
       COALESCE(validation_status, 'unchecked'), COALESCE(validation_message, ''),
       COALESCE(content_type, ''), COALESCE(last_checked, '')
FROM stations
ORDER BY sort_order, name`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	stations := []Station{}
	for rows.Next() {
		var station Station
		var favorite boolInt
		if err := rows.Scan(
			&station.ID, &station.Name, &station.URL, &station.Category, &favorite, &station.SortOrder,
			&station.ValidationStatus, &station.ValidationMessage, &station.ContentType, &station.LastChecked,
		); err != nil {
			return nil, err
		}
		station.Favorite = favorite.Bool()
		stations = append(stations, station)
	}
	return stations, rows.Err()
}

func (s *Store) GetStation(ctx context.Context, id int64) (Station, error) {
	var station Station
	var favorite boolInt
	err := s.db.QueryRowContext(ctx, `
SELECT id, name, url, COALESCE(category, ''), favorite, sort_order,
       COALESCE(validation_status, 'unchecked'), COALESCE(validation_message, ''),
       COALESCE(content_type, ''), COALESCE(last_checked, '')
FROM stations
WHERE id = ?`, id).Scan(
		&station.ID, &station.Name, &station.URL, &station.Category, &favorite, &station.SortOrder,
		&station.ValidationStatus, &station.ValidationMessage, &station.ContentType, &station.LastChecked,
	)
	station.Favorite = favorite.Bool()
	return station, err
}

func (s *Store) CreateStation(ctx context.Context, station Station) (Station, error) {
	now := time.Now().UTC().Format(time.RFC3339)
	result, err := s.db.ExecContext(ctx, `
INSERT INTO stations (name, url, category, favorite, sort_order, validation_status, validation_message, content_type, last_checked, created_at, updated_at)
VALUES (?, ?, ?, ?, (SELECT COALESCE(MAX(sort_order), 0) + 1 FROM stations), ?, ?, ?, ?, ?, ?)`,
		station.Name, station.URL, nullable(station.Category), boolToInt(station.Favorite),
		defaultString(station.ValidationStatus, "unchecked"), nullable(station.ValidationMessage), nullable(station.ContentType), nullable(station.LastChecked),
		now, now)
	if err != nil {
		return Station{}, err
	}
	station.ID, err = result.LastInsertId()
	return station, err
}

func (s *Store) UpdateStation(ctx context.Context, id int64, station Station) (Station, error) {
	now := time.Now().UTC().Format(time.RFC3339)
	result, err := s.db.ExecContext(ctx, `
UPDATE stations
SET name = ?, url = ?, category = ?, favorite = ?,
    validation_status = ?, validation_message = ?, content_type = ?, last_checked = ?,
    updated_at = ?
WHERE id = ?`,
		station.Name, station.URL, nullable(station.Category), boolToInt(station.Favorite),
		defaultString(station.ValidationStatus, "unchecked"), nullable(station.ValidationMessage), nullable(station.ContentType), nullable(station.LastChecked),
		now, id)
	if err != nil {
		return Station{}, err
	}
	affected, err := result.RowsAffected()
	if err != nil {
		return Station{}, err
	}
	if affected == 0 {
		return Station{}, sql.ErrNoRows
	}
	return s.GetStation(ctx, id)
}

func (s *Store) DeleteStation(ctx context.Context, id int64) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()

	if _, err := tx.ExecContext(ctx, `UPDATE devices SET last_station_id = NULL, desired_station_id = NULL, updated_at = ? WHERE last_station_id = ? OR desired_station_id = ?`, time.Now().UTC().Format(time.RFC3339), id, id); err != nil {
		return err
	}
	result, err := tx.ExecContext(ctx, `DELETE FROM stations WHERE id = ?`, id)
	if err != nil {
		return err
	}
	affected, err := result.RowsAffected()
	if err != nil {
		return err
	}
	if affected == 0 {
		return sql.ErrNoRows
	}
	return tx.Commit()
}

func (s *Store) SetDeviceLastStation(ctx context.Context, deviceID, stationID int64) error {
	return s.SetDevicePlaybackIntent(ctx, deviceID, stationID)
}

func (s *Store) SetDevicePlaybackIntent(ctx context.Context, deviceID, stationID int64) error {
	result, err := s.db.ExecContext(ctx, `
UPDATE devices
SET last_station_id = ?, desired_station_id = ?, desired_state = 'playing', updated_at = ?
WHERE id = ?`, stationID, stationID, time.Now().UTC().Format(time.RFC3339), deviceID)
	return rowsAffectedErr(result, err)
}

func (s *Store) SetDeviceDesiredState(ctx context.Context, deviceID int64, desiredState string) error {
	result, err := s.db.ExecContext(ctx, `
UPDATE devices
SET desired_state = ?, updated_at = ?
WHERE id = ?`, desiredState, time.Now().UTC().Format(time.RFC3339), deviceID)
	return rowsAffectedErr(result, err)
}

func (s *Store) SetDevicePreferredVolume(ctx context.Context, deviceID int64, volume int) error {
	result, err := s.db.ExecContext(ctx, `
UPDATE devices
SET preferred_volume = ?, updated_at = ?
WHERE id = ?`, volume, time.Now().UTC().Format(time.RFC3339), deviceID)
	return rowsAffectedErr(result, err)
}

func (s *Store) CreateCommand(ctx context.Context, deviceID *int64, command string, target CommandTarget) (CommandLog, error) {
	now := time.Now().UTC().Format(time.RFC3339)
	var id any
	if deviceID != nil {
		id = *deviceID
	}
	result, err := s.db.ExecContext(ctx, `
INSERT INTO command_logs (device_id, command, status, message, station_id, volume, target_state, created_at, updated_at)
VALUES (?, ?, 'pending', '', ?, ?, ?, ?, ?)`,
		id, command, optionalInt64(target.StationID), optionalInt(target.Volume), nullable(target.TargetState), now, now)
	if err != nil {
		return CommandLog{}, err
	}
	commandID, err := result.LastInsertId()
	if err != nil {
		return CommandLog{}, err
	}
	return s.GetCommand(ctx, commandID)
}

func (s *Store) GetCommand(ctx context.Context, id int64) (CommandLog, error) {
	var command CommandLog
	err := s.db.QueryRowContext(ctx, `
SELECT id, device_id, command, status, COALESCE(message, ''), station_id, volume,
       COALESCE(target_state, ''), created_at, COALESCE(updated_at, ''), COALESCE(completed_at, '')
FROM command_logs
WHERE id = ?`, id).Scan(
		&command.ID, &command.DeviceID, &command.Command, &command.Status, &command.Message,
		&command.StationID, &command.Volume, &command.TargetState,
		&command.CreatedAt, &command.UpdatedAt, &command.CompletedAt,
	)
	return command, err
}

func (s *Store) FinishCommand(ctx context.Context, id int64, status, message string) (CommandLog, error) {
	now := time.Now().UTC().Format(time.RFC3339)
	result, err := s.db.ExecContext(ctx, `
UPDATE command_logs
SET status = ?, message = ?, updated_at = ?, completed_at = ?
WHERE id = ?`, status, message, now, now, id)
	if err := rowsAffectedErr(result, err); err != nil {
		return CommandLog{}, err
	}
	return s.GetCommand(ctx, id)
}

func (s *Store) ListRecentCommands(ctx context.Context, limit int) ([]CommandLog, error) {
	if limit <= 0 || limit > 100 {
		limit = 50
	}
	rows, err := s.db.QueryContext(ctx, `
SELECT id, device_id, command, status, COALESCE(message, ''), station_id, volume,
       COALESCE(target_state, ''), created_at, COALESCE(updated_at, ''), COALESCE(completed_at, '')
FROM command_logs
ORDER BY id DESC
LIMIT ?`, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	commands := []CommandLog{}
	for rows.Next() {
		var command CommandLog
		if err := rows.Scan(
			&command.ID, &command.DeviceID, &command.Command, &command.Status, &command.Message,
			&command.StationID, &command.Volume, &command.TargetState,
			&command.CreatedAt, &command.UpdatedAt, &command.CompletedAt,
		); err != nil {
			return nil, err
		}
		commands = append(commands, command)
	}
	return commands, rows.Err()
}

func (s *Store) ReorderDevices(ctx context.Context, ids []int64) error {
	return s.reorder(ctx, "devices", ids)
}

func (s *Store) ReorderStations(ctx context.Context, ids []int64) error {
	return s.reorder(ctx, "stations", ids)
}

func (s *Store) reorder(ctx context.Context, table string, ids []int64) error {
	if table != "devices" && table != "stations" {
		return fmt.Errorf("unsupported reorder table %q", table)
	}

	rows, err := s.db.QueryContext(ctx, fmt.Sprintf(`SELECT id FROM %s`, table))
	if err != nil {
		return err
	}
	defer rows.Close()

	existing := map[int64]bool{}
	for rows.Next() {
		var id int64
		if err := rows.Scan(&id); err != nil {
			return err
		}
		existing[id] = true
	}
	if err := rows.Err(); err != nil {
		return err
	}
	if len(ids) != len(existing) {
		return fmt.Errorf("order must include every item exactly once")
	}
	seen := map[int64]bool{}
	for _, id := range ids {
		if !existing[id] || seen[id] {
			return fmt.Errorf("order must include every item exactly once")
		}
		seen[id] = true
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()

	now := time.Now().UTC().Format(time.RFC3339)
	for index, id := range ids {
		if _, err := tx.ExecContext(ctx, fmt.Sprintf(`UPDATE %s SET sort_order = ?, updated_at = ? WHERE id = ?`, table), index+1, now, id); err != nil {
			return err
		}
	}
	return tx.Commit()
}

func (s *Store) UpsertStatus(ctx context.Context, status DeviceStatus) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()

	_, err = tx.ExecContext(ctx, `
	INSERT INTO device_status (
	  device_id, online, agent_online, mpd_online, mpd_state, current_station, current_url, current_title,
	  volume, agent_version, agent_hostname, uptime_seconds, disk_free_bytes, disk_total_bytes,
	  error_message, last_checked
	)
	VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
	ON CONFLICT(device_id) DO UPDATE SET
	  online = excluded.online,
	  agent_online = excluded.agent_online,
	  mpd_online = excluded.mpd_online,
	  mpd_state = excluded.mpd_state,
	  current_station = excluded.current_station,
	  current_url = excluded.current_url,
	  current_title = excluded.current_title,
	  volume = excluded.volume,
	  agent_version = COALESCE(excluded.agent_version, agent_version),
	  agent_hostname = COALESCE(excluded.agent_hostname, agent_hostname),
	  uptime_seconds = COALESCE(excluded.uptime_seconds, uptime_seconds),
	  disk_free_bytes = COALESCE(excluded.disk_free_bytes, disk_free_bytes),
	  disk_total_bytes = COALESCE(excluded.disk_total_bytes, disk_total_bytes),
	  error_message = excluded.error_message,
	  last_checked = excluded.last_checked`,
		status.DeviceID, boolToInt(status.Online), boolToInt(status.AgentOnline), boolToInt(status.MPDOnline),
		status.MPDState, status.CurrentStation, status.CurrentURL, status.CurrentTitle,
		status.Volume, nullable(status.AgentVersion), nullable(status.AgentHostname), optionalInt64(status.UptimeSeconds),
		optionalInt64(status.DiskFreeBytes), optionalInt64(status.DiskTotalBytes),
		status.ErrorMessage, status.LastChecked)
	if err != nil {
		return err
	}
	if status.CurrentURL != "" {
		now := time.Now().UTC().Format(time.RFC3339)
		if _, err := tx.ExecContext(ctx, `
UPDATE devices
SET last_station_id = (SELECT id FROM stations WHERE url = ? ORDER BY sort_order, id LIMIT 1),
    updated_at = ?
WHERE id = ?
  AND EXISTS (SELECT 1 FROM stations WHERE url = ?)`,
			status.CurrentURL, now, status.DeviceID, status.CurrentURL); err != nil {
			return err
		}
	}
	return tx.Commit()
}

func (s *Store) LogCommand(ctx context.Context, deviceID *int64, command, status, message string) error {
	var id any
	if deviceID != nil {
		id = *deviceID
	}
	_, err := s.db.ExecContext(ctx, `
INSERT INTO command_logs (device_id, command, status, message, created_at)
VALUES (?, ?, ?, ?, ?)`, id, command, status, message, time.Now().UTC().Format(time.RFC3339))
	return err
}

type boolInt int

func (b boolInt) Bool() bool {
	return b != 0
}

func boolToInt(value bool) int {
	if value {
		return 1
	}
	return 0
}

func nullable(value string) any {
	if value == "" {
		return nil
	}
	return value
}

func rowsAffectedErr(result sql.Result, err error) error {
	if err != nil {
		return err
	}
	affected, err := result.RowsAffected()
	if err != nil {
		return err
	}
	if affected == 0 {
		return sql.ErrNoRows
	}
	return nil
}

func optionalInt64(value *int64) any {
	if value == nil {
		return nil
	}
	return *value
}

func optionalInt(value *int) any {
	if value == nil {
		return nil
	}
	return *value
}

func defaultString(value, fallback string) string {
	if value == "" {
		return fallback
	}
	return value
}
