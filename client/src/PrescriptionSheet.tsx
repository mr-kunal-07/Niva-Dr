import { useEffect, useState } from "react";
import { Download, MessageCircle } from "lucide-react";
import {
  date,
  patientID,
  useAPI,
  type ClinicProfile,
  type Patient,
  type Visit,
} from "./api";
import { downloadFile, prescriptionFile } from "./Prescription";
import { Modal, ErrorBox } from "./ui";

export function PrescriptionSheet({
  p,
  v,
  close,
}: {
  p: Patient;
  v: Visit;
  close: () => void;
}) {
  const profile = useAPI<ClinicProfile>("profile");
  const [file, ready] = useState<File>();
  const [failure, fail] = useState("");
  const [allowed, allow] = useState(false);
  const [sharing, pending] = useState(false);
  const [manual, attach] = useState(false);
  useEffect(() => {
    let active = true;
    if (profile.data) {
      prescriptionFile(p, v, profile.data)
        .then((data) => {
          if (active) ready(data);
        })
        .catch(() => {
          if (active)
            fail(
              "Could not prepare the PDF. Close and retry from the saved visit.",
            );
        });
    }
    return () => {
      active = false;
    };
  }, [p, v, profile.data]);
  async function share() {
    if (!file || !allowed || sharing) return;
    // The share call has to run inside the user's click, after PDF preparation.
    const payload = { files: [file] };
    pending(true);
    try {
      if (!navigator.share || !navigator.canShare?.(payload)) {
        attach(true);
        return;
      }
      await navigator.share(payload);
    } catch (e) {
      if (!(e instanceof DOMException && e.name === "AbortError")) attach(true);
    } finally {
      pending(false);
    }
  }
  return (
    <Modal title="Prescription" close={close}>
      <div className="stack rx-preview">
        <div>
          <strong>
            {p.name} · {patientID(p.number)}
          </strong>
          <small>Saved visit · {date(v.visitedOn)}</small>
        </div>
        <div className="rx-paper">
          <strong>{profile.data?.clinicName || "Clinic"}</strong>
          <h3>Rx</h3>
          <p>{v.treatment}</p>
          {v.advice && (
            <>
              <strong>Advice and precautions</strong>
              <p>{v.advice}</p>
            </>
          )}
          {v.followUp && <p>Follow-up · {date(v.followUp)}</p>}
        </div>
        <small>
          Check the final directions and sign the prescription before
          dispensing. The PDF has a signature line. The transcript and private
          notes are excluded.
        </small>
        <ErrorBox error={profile.error || failure} />
        <button
          className="primary"
          type="button"
          disabled={!file}
          onClick={() => file && downloadFile(file, file.name)}
        >
          <Download />
          Download prescription PDF
        </button>
        <label className="check">
          <input
            type="checkbox"
            checked={allowed}
            onChange={(e) => {
              allow(e.target.checked);
              attach(false);
            }}
          />
          The patient agrees to WhatsApp sharing. I verified the recipient at{" "}
          {p.phone}.
        </label>
        <button
          type="button"
          className="secondary"
          disabled={!file || !allowed || sharing}
          onClick={share}
        >
          <MessageCircle />
          Share on WhatsApp
        </button>
        {manual ? (
          <div className="notice" role="status">
            This browser cannot attach the PDF directly. Download it above, open
            the patient’s chat and attach it as a document.
            <a
              className="link"
              target="_blank"
              rel="noreferrer"
              href={"https://wa.me/" + p.phone.replace(/\D/g, "")}
            >
              Open WhatsApp chat
            </a>
          </div>
        ) : (
          <small>
            Choose WhatsApp and verify the patient again in the share menu.
            Nothing is sent automatically.
          </small>
        )}
        <button type="button" className="secondary" onClick={close}>
          Done
        </button>
      </div>
    </Modal>
  );
}
