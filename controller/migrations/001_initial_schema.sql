CREATE TABLE IF NOT EXISTS devices (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL,
    host TEXT NOT NULL,
    agent_port INTEGER NOT NULL DEFAULT 8081,
    mpd_port INTEGER NOT NULL DEFAULT 6600,
    enabled INTEGER NOT NULL DEFAULT 1,
    auto_recovery_enabled INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS stations (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL,
    url TEXT NOT NULL,
    category TEXT,
    favorite INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS device_status (
    device_id INTEGER PRIMARY KEY,
    online INTEGER NOT NULL DEFAULT 0,
    agent_online INTEGER NOT NULL DEFAULT 0,
    mpd_online INTEGER NOT NULL DEFAULT 0,
    mpd_state TEXT,
    current_station TEXT,
    current_url TEXT,
    volume INTEGER,
    error_message TEXT,
    last_checked TEXT,
    FOREIGN KEY (device_id) REFERENCES devices(id) ON DELETE CASCADE
);

CREATE TABLE IF NOT EXISTS command_logs (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    device_id INTEGER,
    command TEXT NOT NULL,
    status TEXT NOT NULL,
    message TEXT,
    created_at TEXT NOT NULL,
    FOREIGN KEY (device_id) REFERENCES devices(id) ON DELETE SET NULL
);

CREATE TABLE IF NOT EXISTS settings (
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS sleep_timers (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    device_id INTEGER,
    action TEXT NOT NULL,
    scheduled_at TEXT NOT NULL,
    active INTEGER NOT NULL DEFAULT 1,
    created_at TEXT NOT NULL,
    FOREIGN KEY (device_id) REFERENCES devices(id) ON DELETE CASCADE
);
