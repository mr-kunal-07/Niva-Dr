-- Dates and times are clinic-local (Asia/Kolkata). Public booking is opt-in.
ALTER TABLE niva.owners
  ADD COLUMN booking_hours jsonb,
  ADD COLUMN booking_version bigint NOT NULL DEFAULT 0,
  ADD COLUMN booking_token text UNIQUE;
GRANT UPDATE (booking_hours,booking_version,booking_token) ON niva.owners TO niva_runtime;

CREATE TABLE niva.appointments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id uuid NOT NULL REFERENCES niva.owners,
  patient_id uuid,
  guest_name text NOT NULL DEFAULT '',
  guest_phone text NOT NULL DEFAULT '',
  appointment_day date NOT NULL,
  start_minute integer NOT NULL CHECK (start_minute BETWEEN 0 AND 1439),
  duration integer NOT NULL CHECK (duration BETWEEN 5 AND 180),
  reason text NOT NULL DEFAULT '',
  status text NOT NULL CHECK (status IN ('scheduled','checked_in','waiting','in_consultation','completed','cancelled','no_show')),
  source text NOT NULL CHECK (source IN ('clinic','online','walk_in')),
  version bigint NOT NULL DEFAULT 1,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (owner_id,patient_id) REFERENCES niva.patients(owner_id,id),
  CHECK (patient_id IS NOT NULL OR (source='online' AND guest_name<>'' AND guest_phone<>''))
);
CREATE INDEX appointment_calendar ON niva.appointments(owner_id,appointment_day,start_minute);
CREATE INDEX appointment_patient ON niva.appointments(owner_id,patient_id);
-- Walk-ins go into a waiting queue, not a timed reservation.
CREATE UNIQUE INDEX booked_slot ON niva.appointments(owner_id,appointment_day,start_minute)
  WHERE source<>'walk_in' AND status NOT IN ('cancelled','no_show');
CREATE UNIQUE INDEX present_once ON niva.appointments(owner_id,patient_id,appointment_day)
  WHERE status IN ('checked_in','waiting','in_consultation');
REVOKE ALL ON niva.appointments FROM PUBLIC;
GRANT SELECT,INSERT ON niva.appointments TO niva_runtime;
GRANT UPDATE(patient_id,appointment_day,start_minute,duration,status,source,version,updated_at)
  ON niva.appointments TO niva_runtime;
