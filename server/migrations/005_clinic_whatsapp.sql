ALTER TABLE niva.owners
  ADD COLUMN IF NOT EXISTS whatsapp_number text NOT NULL DEFAULT ''
    CHECK (whatsapp_number = '' OR whatsapp_number ~ '^[+][1-9][0-9]{7,14}$');
GRANT UPDATE (whatsapp_number) ON niva.owners TO niva_runtime;
