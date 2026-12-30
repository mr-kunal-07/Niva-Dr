-- Unrecorded charges are distinct from a free consultation.
ALTER TABLE niva.visits
    ADD COLUMN IF NOT EXISTS total_charge numeric(12,2) CHECK (total_charge >= 0);
