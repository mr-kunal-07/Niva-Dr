import { useEffect, useRef, useState } from "react";
import {
  Check,
  ClipboardList,
  Mic,
  Square,
  AudioLines,
  ArrowLeft,
} from "lucide-react";
import {
  api,
  date,
  useAPI,
  type ClinicProfile,
  patientID,
  type Patient,
  type Visit,
} from "./api";
import { ErrorBox, Modal } from "./ui";
import { useConversation } from "./useConversation";
import "./conversation.css";

const labels = {
  complaint: "Reason for visit",
  treatment: "Treatment and medicines",
  advice: "Advice and precautions",
  notes: "Clinical notes · private",
};
type Key = keyof typeof labels;
type Sections = Pick<Visit, Key>;
type Formatted = Omit<Sections, "treatment"> & {
  medicines: string[];
  warnings: string[];
  provider?: string;
};
const keys = Object.keys(labels) as Key[];

export function Conversation({
  patient,
  visitedOn,
  language,
  existing,
  apply,
  close,
}: {
  patient: Patient;
  visitedOn: string;
  language: string;
  existing: Sections;
  apply: (sections: Sections) => void;
  close: () => void;
}) {
  const [lang, setLang] = useState(language === "hi" ? "hi" : "en");
  const mic = useConversation(lang);
  const [consent, setConsent] = useState(false);
  const profile = useAPI<ClinicProfile>("profile");
  const service = useAPI<{
    enabled: boolean;
    provider: string;
    external?: boolean;
  }>("consultation-assistant");
  const external =
    service.data?.external === true && service.data.provider === "Gemini";
  const available =
    service.data?.enabled === true &&
    (external ||
      (service.data.provider === "Niva clinic server" &&
        (service.data.external === false ||
          service.data.external === undefined)));
  const [permission, allowSending] = useState(false);
  const [preparedBy, credit] = useState("");
  const [draft, setDraft] = useState<Sections>();
  const [warnings, setWarnings] = useState<string[]>([]);
  const [reviewed, confirm] = useState(false);
  const [working, setWorking] = useState(false);
  const [failure, fail] = useState("");
  const pending = useRef<AbortController | null>(null);
  const input = useRef<HTMLTextAreaElement>(null);
  const source = useRef<HTMLTextAreaElement>(null);
  const [selection, select] = useState("");
  const [target, choose] = useState<Key>("notes");
  const top = useRef<HTMLDivElement>(null);
  const active = mic.busy || working;
  const reviewMode = !!draft;
  const clock =
    Math.floor(mic.elapsed / 60) +
    ":" +
    String(mic.elapsed % 60).padStart(2, "0");
  useEffect(
    () => () => {
      pending.current?.abort();
      pending.current = null;
    },
    [],
  );
  useEffect(() => {
    if (!mic.busy || !input.current) return;
    input.current.scrollTop = input.current.scrollHeight;
  }, [mic.preview, mic.busy]);
  useEffect(() => {
    const dialog = top.current?.closest("dialog");
    if (dialog) dialog.scrollTop = 0;
  }, [reviewMode]);
  useEffect(() => {
    if (!active && !mic.text && !reviewMode) return;
    const guard = (event: BeforeUnloadEvent) => {
      event.preventDefault();
      event.returnValue = true;
    };
    window.addEventListener("beforeunload", guard);
    return () => window.removeEventListener("beforeunload", guard);
  }, [active, !!mic.text, reviewMode]);
  useEffect(() => {
    const field = source.current;
    if (!field) return;
    // The native select event also covers touch handles and range selections
    // without requiring a key press or mouseup on the textarea.
    const capture = () => {
      select(
        field.value.slice(field.selectionStart, field.selectionEnd).trim(),
      );
    };
    field.addEventListener("select", capture);
    field.addEventListener("selectionchange", capture);
    return () => {
      field.removeEventListener("select", capture);
      field.removeEventListener("selectionchange", capture);
    };
  }, [reviewMode]);
  function leave() {
    if (
      (mic.text || active || draft) &&
      !window.confirm(
        "Discard this conversation and its unsaved review? The visit form will stay open.",
      )
    )
      return;
    pending.current?.abort();
    mic.cancel();
    close();
  }
  function prepare(output?: Formatted) {
    const additions: Sections = {
      complaint: output?.complaint ?? "",
      treatment: output?.medicines.join("\n") ?? "",
      advice: output?.advice ?? "",
      notes: output?.notes ?? "",
    };
    // Review the complete final state, including any current template entries.
    for (const key of keys) {
      const old = existing[key].trim();
      if (!old) continue;
      if (!additions[key] || old === additions[key]) additions[key] = old;
      else
        additions[key] =
          old + (key === "complaint" ? " · " : "\n") + additions[key];
    }
    credit(
      output ? output.provider || "Niva clinic server" : "Entered manually",
    );
    allowSending(false);
    setDraft(additions);
    select("");
    setWarnings(output?.warnings ?? []);
    confirm(false);
    fail("");
  }
  async function generate() {
    if (
      !available ||
      (external && !permission) ||
      !consent ||
      active ||
      !mic.text.trim() ||
      pending.current ||
      mic.text.length > 32000
    )
      return;
    const ac = new AbortController();
    pending.current = ac;
    const timer = window.setTimeout(() => ac.abort(), 45000);
    setWorking(true);
    fail("");
    try {
      const result = await api<Formatted>(
        "consultation-assistant",
        {
          transcript: mic.text.trim(),
          consent: true,
          ...(external ? { geminiConsent: true } : {}),
        },
        "POST",
        ac.signal,
      );
      if (ac.signal.aborted) return;
      if (
        (result.provider || "Niva clinic server") !== service.data?.provider ||
        !Array.isArray(result.medicines) ||
        !Array.isArray(result.warnings) ||
        ![
          result.complaint,
          result.notes,
          result.advice,
          ...result.medicines,
          ...result.warnings,
        ].every((v) => typeof v === "string")
      )
        throw Error("Unverified response");
      prepare(result);
    } catch {
      if (pending.current === ac) {
        allowSending(false);
        service.reload();
        fail(
          "Could not verify the report. Your transcript is still here. Retry or fill the template manually.",
        );
      }
    } finally {
      clearTimeout(timer);
      if (pending.current === ac) {
        pending.current = null;
        setWorking(false);
      }
    }
  }
  const invalid = draft && keys.some((k) => draft[k].length > 4000);
  return (
    <Modal
      title={draft ? "Consultation report" : "Record conversation"}
      fullScreen
      close={leave}
    >
      <div className="stack conversation" ref={top}>
        {draft ? (
          <header className="report-heading">
            <div className="report-identity">
              {profile.data?.logo && <img src={profile.data.logo} alt="" />}
              <div>
                <small>{profile.data?.clinicName || "Clinic"}</small>
                <strong>
                  {patient.name} · {patientID(patient.number)}
                </strong>
              </div>
            </div>
            <div className="report-meta">
              <strong>{visitedOn ? date(visitedOn) : "Date pending"}</strong>
              <small>Draft · {preparedBy}</small>
            </div>
          </header>
        ) : (
          <div className="between">
            <strong>
              {patient.name} · {patientID(patient.number)}
            </strong>
            <select
              aria-label="Conversation language"
              value={lang}
              disabled={active}
              onChange={(e) => setLang(e.target.value)}
            >
              <option value="en">English (IN)</option>
              <option value="hi">हिन्दी</option>
            </select>
          </div>
        )}
        {draft ? (
          <>
            <details className="transcript-source">
              <summary>Compare with transcript</summary>
              <textarea
                aria-label="Original conversation"
                readOnly
                rows={5}
                value={mic.text}
                ref={source}
              />
              <small>
                Select words from the transcript to add them to a section.
              </small>
              <div className="actions">
                <select
                  aria-label="Destination section"
                  value={target}
                  onChange={(e) => choose(e.target.value as Key)}
                >
                  {keys.map((key) => (
                    <option key={key} value={key}>
                      {labels[key]}
                    </option>
                  ))}
                </select>
                <button
                  type="button"
                  className="secondary"
                  disabled={!selection}
                  onClick={() => {
                    if (!selection) return;
                    setDraft({
                      ...draft,
                      [target]: [draft[target], selection]
                        .filter(Boolean)
                        .join(target === "complaint" ? " " : "\n"),
                    });
                    select("");
                    confirm(false);
                  }}
                >
                  Add selection
                </button>
              </div>
            </details>
            {patient.allergies && (
              <div className="notice">
                Recorded allergies · {patient.allergies}
              </div>
            )}
            {warnings.length > 0 && (
              <div className="notice" role="status">
                <ul>
                  {warnings.map((w) => (
                    <li key={w}>{w}</li>
                  ))}
                </ul>
              </div>
            )}
            <small>
              Check speakers, corrections and duplicates. The visit report
              includes the reason, medicines, advice and any follow-up date.
              Notes stay private.
              {keys.some((k) => existing[k].trim()) &&
                " Your existing entries are included. Resolve any conflicts before applying."}
            </small>
            <div className="report-fields">
              {keys.map((k, index) => (
                <label key={k}>
                  <span>
                    <b aria-hidden="true">
                      {String(index + 1).padStart(2, "0")}
                    </b>
                    {labels[k]}
                  </span>
                  <textarea
                    rows={k === "treatment" ? 3 : 2}
                    aria-label={"Review " + labels[k]}
                    value={draft[k]}
                    onChange={(e) => {
                      setDraft({ ...draft, [k]: e.target.value });
                      confirm(false);
                    }}
                  />
                  {draft[k].length > 4000 && (
                    <small className="danger">
                      Shorten to 4,000 characters. {draft[k].length} entered.
                    </small>
                  )}
                </label>
              ))}
            </div>
            <label className="check">
              <input
                type="checkbox"
                checked={reviewed}
                onChange={(e) => confirm(e.target.checked)}
              />
              I verified the patient, medicines, strengths, doses, timing,
              duration, allergies and instructions.
            </label>
            <div className="actions end">
              <button
                type="button"
                className="secondary"
                onClick={() => {
                  if (
                    window.confirm(
                      "Return to the transcript? Edits in this review will be discarded.",
                    )
                  )
                    setDraft(undefined);
                }}
              >
                <ArrowLeft />
                Transcript
              </button>
              <button
                type="button"
                className="primary"
                disabled={
                  !reviewed || invalid || !keys.some((k) => draft[k].trim())
                }
                onClick={() => apply(draft)}
              >
                <Check />
                Apply to visit
              </button>
            </div>
          </>
        ) : (
          <>
            <p>
              Place the device between you and the patient. TinyASR listens to
              one microphone for up to 15 minutes per recording. It cannot tell
              who spoke.
            </p>
            <label className="check">
              <input
                type="checkbox"
                checked={consent}
                disabled={active}
                onChange={(e) => {
                  setConsent(e.target.checked);
                  allowSending(false);
                }}
              />
              Everyone agrees to recording
            </label>
            <div className="capture-bar">
              {mic.busy ? (
                <>
                  <span role="status">
                    <AudioLines />
                    {mic.phase === "opening"
                      ? "Starting…"
                      : mic.phase === "finishing"
                        ? "Finishing…"
                        : clock}
                  </span>
                  {mic.phase === "recording" && (
                    <button
                      type="button"
                      className="secondary danger"
                      onClick={mic.stop}
                    >
                      <Square />
                      Stop recording
                    </button>
                  )}
                  <button type="button" className="link" onClick={mic.cancel}>
                    Cancel recording
                  </button>
                </>
              ) : (
                <button
                  type="button"
                  className="primary"
                  disabled={!consent || working || mic.text.length >= 32000}
                  onClick={() => {
                    fail("");
                    allowSending(false);
                    void mic.start();
                  }}
                >
                  <Mic />
                  {mic.text.trim() ? "Continue recording" : "Start recording"}
                </button>
              )}
            </div>
            <ErrorBox error={mic.error || failure} />
            <label>
              Consultation transcript
              <textarea
                ref={input}
                aria-label="Consultation transcript"
                rows={7}
                maxLength={32000}
                readOnly={active}
                placeholder="Record or paste the conversation here. Correct names and doses, and add Doctor: or Patient: where needed."
                value={mic.busy ? mic.preview : mic.text}
                onChange={(e) => {
                  allowSending(false);
                  mic.setText(e.target.value);
                  fail("");
                }}
              />
            </label>
            {available ? (
              <div className="report-service">
                <small>
                  {external
                    ? "Gemini will receive the full transcript through Niva to organise this report."
                    : "Niva’s clinic server will organise this transcript into a report. Gemini is off."}{" "}
                  Audio stays on this device.
                </small>
                {external && (
                  <label className="check">
                    <input
                      type="checkbox"
                      disabled={active || !consent || !mic.text.trim()}
                      checked={permission}
                      onChange={(e) => allowSending(e.target.checked)}
                    />
                    Everyone agrees to send this transcript to Google Gemini.
                  </label>
                )}
              </div>
            ) : service.error || service.data ? (
              <div className="notice">
                Report service unavailable. You can still fill the template
                manually.{" "}
                <button type="button" className="link" onClick={service.reload}>
                  Check again
                </button>
              </div>
            ) : (
              <small role="status">Checking report service…</small>
            )}
            {mic.text.length > 32000 && (
              <div className="notice">
                Shorten the transcript to 32,000 characters to format it.
              </div>
            )}
            <div className="actions end">
              <button
                type="button"
                className="link"
                disabled={active || !consent || !mic.text.trim()}
                onClick={() => prepare()}
              >
                Fill manually
              </button>
              <button
                type="button"
                className="primary"
                disabled={
                  active ||
                  !available ||
                  (external && !permission) ||
                  !consent ||
                  !mic.text.trim() ||
                  mic.text.length > 32000
                }
                onClick={generate}
              >
                <ClipboardList />
                {working ? "Generating…" : "Generate report"}
              </button>
            </div>
          </>
        )}
      </div>
    </Modal>
  );
}
