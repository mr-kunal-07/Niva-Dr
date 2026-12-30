-- Apply with psql -1 -v ON_ERROR_STOP=1 on an existing Niva installation.
-- Existing owners start with the built-in portal name and mark.
ALTER TABLE niva.owners
    ADD COLUMN IF NOT EXISTS clinic_name text NOT NULL DEFAULT ''
        CHECK (char_length(clinic_name) <= 100),
    ADD COLUMN IF NOT EXISTS clinic_logo bytea
        CHECK (octet_length(clinic_logo) <= 1048576),
    ADD COLUMN IF NOT EXISTS profile_version bigint NOT NULL DEFAULT 0;

GRANT UPDATE (clinic_name, clinic_logo, profile_version) ON niva.owners TO niva_runtime;
