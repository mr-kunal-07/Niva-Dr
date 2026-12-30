-- Existing patients keep a NULL photo until one is uploaded.
ALTER TABLE niva.patients
    ADD COLUMN IF NOT EXISTS photo bytea
        CHECK (octet_length(photo) BETWEEN 1 AND 524288);
