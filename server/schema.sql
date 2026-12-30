-- One-time provisioning. Run with psql as a migration administrator.
-- Use an empty namespace. Abort on a pre-existing schema or role.
\set ON_ERROR_STOP on
BEGIN;
CREATE SCHEMA niva;
REVOKE ALL ON SCHEMA niva FROM PUBLIC;
CREATE ROLE niva_runtime LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT NOBYPASSRLS;
GRANT USAGE ON SCHEMA niva TO niva_runtime;

CREATE TABLE niva.owners(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 email text NOT NULL UNIQUE,
 password_hash text NOT NULL, created_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX single_owner ON niva.owners ((true));
CREATE TABLE niva.sessions(
 digest bytea PRIMARY KEY, owner_id uuid NOT NULL REFERENCES niva.owners,
 expires_at timestamptz NOT NULL
);
CREATE TABLE niva.patients(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 owner_id uuid NOT NULL REFERENCES niva.owners,
 number bigint GENERATED ALWAYS AS IDENTITY (START WITH 1001) UNIQUE,
 name text NOT NULL CHECK (length(trim(name)) > 0), dob date NOT NULL, gender text NOT NULL,
 phone text NOT NULL, email text NOT NULL DEFAULT '', address text NOT NULL DEFAULT '',
 blood_group text NOT NULL DEFAULT '', conditions text NOT NULL DEFAULT '',
 allergies text NOT NULL DEFAULT '', treatments text NOT NULL DEFAULT '',
 sms_consent boolean NOT NULL DEFAULT false, whatsapp_consent boolean NOT NULL DEFAULT false,
 archived boolean NOT NULL DEFAULT false,
 created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE (owner_id,id)
);
CREATE INDEX patient_directory ON niva.patients(owner_id,archived,created_at DESC);
CREATE INDEX patient_contact ON niva.patients(owner_id,phone);
CREATE TABLE niva.visits(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 owner_id uuid NOT NULL, patient_id uuid NOT NULL, visited_on date NOT NULL,
 complaint text NOT NULL, diagnosis text NOT NULL DEFAULT '', treatment text NOT NULL DEFAULT '',
 advice text NOT NULL DEFAULT '', notes text NOT NULL DEFAULT '',
 created_at timestamptz NOT NULL DEFAULT now(),
 FOREIGN KEY (owner_id,patient_id) REFERENCES niva.patients(owner_id,id)
);
CREATE INDEX history ON niva.visits(owner_id,patient_id,visited_on DESC,created_at DESC);
CREATE INDEX daily_visits ON niva.visits(owner_id,visited_on);
CREATE TABLE niva.reminders(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 owner_id uuid NOT NULL, patient_id uuid NOT NULL, recipient text NOT NULL,
 due_at timestamptz NOT NULL, follow_up date NOT NULL,
 channel text NOT NULL CHECK (channel IN ('sms','whatsapp')),
 status text NOT NULL DEFAULT 'scheduled' CHECK (status IN ('scheduled','sending','accepted','delivered','failed','cancelled','unknown')),
 created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(),
 provider_sid text NOT NULL DEFAULT '', last_error text NOT NULL DEFAULT '',
 FOREIGN KEY (owner_id,patient_id) REFERENCES niva.patients(owner_id,id)
);
CREATE INDEX reminder_queue ON niva.reminders(status,due_at);
CREATE UNIQUE INDEX reminder_once ON niva.reminders(owner_id,patient_id,channel,follow_up) WHERE status <> 'cancelled';
CREATE TABLE niva.audit_log(
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, owner_id uuid NOT NULL REFERENCES niva.owners,
 action text NOT NULL, target text NOT NULL, created_at timestamptz NOT NULL DEFAULT now()
);
-- Application role is not the table owner and does not have clinical DELETE privileges.
REVOKE ALL ON ALL TABLES IN SCHEMA niva FROM PUBLIC;
GRANT SELECT,INSERT ON niva.owners,niva.patients,niva.visits,niva.reminders TO niva_runtime;
GRANT SELECT,INSERT,DELETE ON niva.sessions TO niva_runtime;
GRANT UPDATE ON niva.patients,niva.reminders TO niva_runtime;
GRANT UPDATE (password_hash) ON niva.owners TO niva_runtime;
GRANT INSERT ON niva.audit_log TO niva_runtime;
GRANT USAGE ON ALL SEQUENCES IN SCHEMA niva TO niva_runtime;
\ir migrations/001_clinic_profile.sql
\ir migrations/002_patient_photo.sql
\ir migrations/003_visit_charge.sql
\ir migrations/004_visit_follow_up.sql
\ir migrations/005_clinic_whatsapp.sql
\ir migrations/006_visit_deletion.sql
\ir migrations/007_appointments.sql
\ir migrations/008_consultations.sql
\ir migrations/009_permanent_deletion.sql
COMMIT;
