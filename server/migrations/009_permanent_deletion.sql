-- Run in one transaction. No existing records are removed by this migration.
-- Keep the old deleted_at filter for previously hidden visits. New removals
-- must go through one of these scoped operations, never a blanket DELETE grant.
CREATE OR REPLACE FUNCTION niva.delete_visit(
    clinic uuid, patient uuid, visit uuid, expected_version integer
) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER STRICT
SET search_path = pg_catalog, pg_temp
AS $$
BEGIN
    PERFORM 1 FROM niva.patients
     WHERE owner_id=clinic AND id=patient AND NOT archived FOR UPDATE;
    IF NOT FOUND THEN RETURN false; END IF;

    PERFORM 1 FROM niva.visits
     WHERE owner_id=clinic AND patient_id=patient AND id=visit
       AND version=expected_version AND deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND OR EXISTS (
        SELECT FROM niva.visit_drafts
         WHERE owner_id=clinic AND patient_id=patient AND visit_id=visit
    ) THEN RETURN false; END IF;

    DELETE FROM niva.visit_files WHERE owner_id=clinic AND patient_id=patient AND visit_id=visit;
    DELETE FROM niva.visit_revisions WHERE owner_id=clinic AND patient_id=patient AND visit_id=visit;
    DELETE FROM niva.visits WHERE owner_id=clinic AND patient_id=patient AND id=visit;
    IF NOT FOUND THEN RAISE EXCEPTION 'Visit removal failed'; END IF;
    INSERT INTO niva.audit_log(owner_id,action,target) VALUES(clinic,'visit.delete',visit::text);
    RETURN true;
END;
$$;
REVOKE ALL ON FUNCTION niva.delete_visit(uuid,uuid,uuid,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION niva.delete_visit(uuid,uuid,uuid,integer) TO niva_runtime;

CREATE OR REPLACE FUNCTION niva.delete_patient(
    clinic uuid, patient uuid, expected_number bigint, expected_update timestamptz,
    expected_count bigint, expected_versions bigint, expected_draft bigint
) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER STRICT
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE
    actual_number bigint;
    last_update timestamptz;
    num_visits bigint;
    versions bigint;
BEGIN
    -- Patient edits, consultation writes and reminder claims take the same lock.
    SELECT number,updated_at INTO actual_number,last_update FROM niva.patients
     WHERE owner_id=clinic AND id=patient FOR UPDATE;
    IF NOT FOUND THEN RETURN 'missing'; END IF;
    IF actual_number<>expected_number OR last_update<>expected_update THEN RETURN 'changed'; END IF;
    SELECT count(*),coalesce(sum(version),0) INTO num_visits,versions FROM niva.visits
     WHERE owner_id=clinic AND patient_id=patient AND deleted_at IS NULL;
    IF num_visits<>expected_count OR versions<>expected_versions OR
       coalesce((SELECT version FROM niva.visit_drafts WHERE owner_id=clinic AND patient_id=patient),0)<>expected_draft
    THEN RETURN 'changed'; END IF;

    -- Allow an in-flight provider request to finish. The reminder worker uses
    -- the same five-minute window for abandoned claims.
    IF EXISTS (SELECT FROM niva.reminders WHERE owner_id=clinic AND patient_id=patient
               AND status='sending' AND updated_at>=now()-interval '5 minutes')
    THEN RETURN 'sending'; END IF;

    -- Never match by phone or name. Unlinked guest bookings and relatives
    -- sharing a number belong to separate records.
    DELETE FROM niva.reminders WHERE owner_id=clinic AND patient_id=patient;
    DELETE FROM niva.appointments WHERE owner_id=clinic AND patient_id=patient;
    DELETE FROM niva.visit_drafts WHERE owner_id=clinic AND patient_id=patient;
    DELETE FROM niva.visit_files WHERE owner_id=clinic AND patient_id=patient;
    DELETE FROM niva.visit_revisions WHERE owner_id=clinic AND patient_id=patient;
    DELETE FROM niva.visits WHERE owner_id=clinic AND patient_id=patient;
    DELETE FROM niva.patients WHERE owner_id=clinic AND id=patient;
    IF NOT FOUND THEN RAISE EXCEPTION 'Patient removal failed'; END IF;
    INSERT INTO niva.audit_log(owner_id,action,target) VALUES(clinic,'patient.delete',patient::text);
    RETURN 'deleted';
END;
$$;
REVOKE ALL ON FUNCTION niva.delete_patient(uuid,uuid,bigint,timestamptz,bigint,bigint,bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION niva.delete_patient(uuid,uuid,bigint,timestamptz,bigint,bigint,bigint) TO niva_runtime;
REVOKE UPDATE (deleted_at) ON niva.visits FROM niva_runtime;
