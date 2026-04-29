ALTER TABLE devices ADD COLUMN sort_order INTEGER NOT NULL DEFAULT 0;
ALTER TABLE stations ADD COLUMN sort_order INTEGER NOT NULL DEFAULT 0;

UPDATE devices SET sort_order = id WHERE sort_order = 0;
UPDATE stations SET sort_order = id WHERE sort_order = 0;

CREATE INDEX IF NOT EXISTS idx_devices_sort_order ON devices(sort_order);
CREATE INDEX IF NOT EXISTS idx_stations_sort_order ON stations(sort_order);
