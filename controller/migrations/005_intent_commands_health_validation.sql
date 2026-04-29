ALTER TABLE devices ADD COLUMN desired_state TEXT NOT NULL DEFAULT 'stopped';
ALTER TABLE devices ADD COLUMN desired_station_id INTEGER REFERENCES stations(id) ON DELETE SET NULL;
ALTER TABLE devices ADD COLUMN preferred_volume INTEGER;

ALTER TABLE device_status ADD COLUMN agent_version TEXT;
ALTER TABLE device_status ADD COLUMN agent_hostname TEXT;
ALTER TABLE device_status ADD COLUMN uptime_seconds INTEGER;
ALTER TABLE device_status ADD COLUMN disk_free_bytes INTEGER;
ALTER TABLE device_status ADD COLUMN disk_total_bytes INTEGER;

ALTER TABLE stations ADD COLUMN validation_status TEXT NOT NULL DEFAULT 'unchecked';
ALTER TABLE stations ADD COLUMN validation_message TEXT;
ALTER TABLE stations ADD COLUMN content_type TEXT;
ALTER TABLE stations ADD COLUMN last_checked TEXT;

ALTER TABLE command_logs ADD COLUMN updated_at TEXT;
ALTER TABLE command_logs ADD COLUMN completed_at TEXT;
ALTER TABLE command_logs ADD COLUMN station_id INTEGER REFERENCES stations(id) ON DELETE SET NULL;
ALTER TABLE command_logs ADD COLUMN volume INTEGER;
ALTER TABLE command_logs ADD COLUMN target_state TEXT;

UPDATE command_logs SET updated_at = created_at WHERE updated_at IS NULL;

CREATE INDEX IF NOT EXISTS idx_command_logs_device_status ON command_logs(device_id, status, id);
CREATE INDEX IF NOT EXISTS idx_stations_validation_status ON stations(validation_status);
