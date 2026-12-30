ALTER TABLE niva.visits ADD COLUMN IF NOT EXISTS deleted_at timestamptz;
GRANT UPDATE (deleted_at) ON niva.visits TO niva_runtime;
