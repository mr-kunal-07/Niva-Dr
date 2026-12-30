-- Drafts are mutable. Prior versions and the original report bytes are append-only.
ALTER TABLE niva.visits
    ADD COLUMN IF NOT EXISTS version integer NOT NULL DEFAULT 1 CHECK (version > 0),
    ADD COLUMN IF NOT EXISTS amount_paid numeric(12,2),
    ADD COLUMN IF NOT EXISTS payment_method text NOT NULL DEFAULT '',
    ADD COLUMN IF NOT EXISTS updated_at timestamptz;
ALTER TABLE niva.visits DROP CONSTRAINT IF EXISTS visits_payment_valid;
ALTER TABLE niva.visits ADD CONSTRAINT visits_payment_valid CHECK (
    (amount_paid IS NULL AND payment_method = '') OR
    (amount_paid IS NOT NULL AND total_charge IS NOT NULL AND amount_paid BETWEEN 0 AND total_charge
     AND ((amount_paid = 0 AND payment_method = '') OR
          (amount_paid > 0 AND payment_method IN ('Cash','UPI','Card','Bank transfer'))))
);
CREATE UNIQUE INDEX IF NOT EXISTS visit_scope ON niva.visits(owner_id,patient_id,id);
CREATE TABLE IF NOT EXISTS niva.visit_revisions(
    owner_id uuid NOT NULL, patient_id uuid NOT NULL, visit_id uuid NOT NULL,
    version integer NOT NULL, snapshot jsonb NOT NULL, corrected_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY(owner_id,patient_id,visit_id,version),
    FOREIGN KEY(owner_id,patient_id,visit_id) REFERENCES niva.visits(owner_id,patient_id,id)
);
CREATE TABLE IF NOT EXISTS niva.visit_files(
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(), owner_id uuid NOT NULL, patient_id uuid NOT NULL,
    visit_id uuid NOT NULL, name text NOT NULL, data bytea NOT NULL CHECK(octet_length(data) BETWEEN 1 AND 5242880),
    created_at timestamptz NOT NULL DEFAULT now(),
    FOREIGN KEY(owner_id,patient_id,visit_id) REFERENCES niva.visits(owner_id,patient_id,id)
);
CREATE INDEX IF NOT EXISTS visit_file_lookup ON niva.visit_files(owner_id,patient_id,visit_id);
CREATE SEQUENCE IF NOT EXISTS niva.draft_versions;
CREATE TABLE IF NOT EXISTS niva.visit_drafts(
    owner_id uuid NOT NULL, patient_id uuid NOT NULL, visit_id uuid,
    fields jsonb NOT NULL, version bigint NOT NULL DEFAULT nextval('niva.draft_versions'),
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY(owner_id,patient_id),
    FOREIGN KEY(owner_id,patient_id) REFERENCES niva.patients(owner_id,id),
    FOREIGN KEY(owner_id,patient_id,visit_id) REFERENCES niva.visits(owner_id,patient_id,id)
);
CREATE TABLE IF NOT EXISTS niva.consultation_templates(
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    owner_id uuid NOT NULL REFERENCES niva.owners,
    name text NOT NULL, complaint text NOT NULL, treatment text NOT NULL, advice text NOT NULL, notes text NOT NULL
);
CREATE UNIQUE INDEX IF NOT EXISTS template_name ON niva.consultation_templates(owner_id,lower(name));

REVOKE ALL ON niva.visit_revisions,niva.visit_files,niva.visit_drafts,niva.consultation_templates FROM PUBLIC;
GRANT SELECT,INSERT ON niva.visit_revisions,niva.visit_files TO niva_runtime;
GRANT SELECT,INSERT,UPDATE,DELETE ON niva.visit_drafts TO niva_runtime;
GRANT USAGE ON SEQUENCE niva.draft_versions TO niva_runtime;
GRANT SELECT,INSERT,DELETE ON niva.consultation_templates TO niva_runtime;
GRANT UPDATE (visited_on,complaint,diagnosis,treatment,advice,notes,total_charge,follow_up,
              amount_paid,payment_method,version,updated_at) ON niva.visits TO niva_runtime;
