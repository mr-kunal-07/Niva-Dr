import {
  ReportPicker,
  type Report,
  filename,
  invalidReports,
} from "./ReportPicker";
import { createPortal, flushSync } from "react-dom";
import { useState, useRef, useEffect, type FormEvent } from "react";
import {
  AudioLines,
  MessageCircle,
  FileDown,
  Check,
  ChevronDown,
  Trash2,
  Paperclip,
  FileText,
  Printer,
  Pencil,
  History,
  CalendarClock,
  IndianRupee,
  Ellipsis,
  SlidersHorizontal,
} from "lucide-react";
import {
  api,
  date,
  today,
  notify,
  patientID,
  useAPI,
  useSave,
  type Visit,
  type Patient,
  type ClinicProfile,
} from "./api";
import { Conversation } from "./Conversation";
import { PrescriptionSheet } from "./PrescriptionSheet";
import { Modal, Loading, ErrorBox } from "./ui";
import { DateField } from "./DateField";
import { VisitMic, useVisitVoice } from "./VisitMic";
import {
  downloadFile,
  generatePrescription,
  downloadVisitReport,
} from "./Prescription";
import { useMobile } from "./mobile";
import "./mobile-visit.css";

type Fields = Omit<Visit, "id" | "createdAt" | "attachments">;
export type Draft = {
  version: number;
  visitId: string;
  updatedAt: string;
  fields: Fields;
};
type Props = {
  p: Patient;
  visits: Visit[];
  editing?: Visit;
  close: () => void;
  done: (suggestion: string) => void;
};
type Template = Pick<Fields, "complaint" | "treatment" | "advice" | "notes"> & {
  id: string;
  name: string;
};
const fresh = (v?: Visit): Fields => ({
  visitedOn: v?.visitedOn ?? today(),
  complaint: v?.complaint ?? "",
  treatment: v?.treatment ?? "",
  notes: v?.notes ?? "",
  advice: v?.advice ?? "",
  diagnosis: v?.diagnosis ?? "",
  totalCharge: v?.totalCharge ?? "",
  amountPaid: v?.amountPaid ?? "",
  paymentMethod: v?.paymentMethod ?? "",
  followUp: v?.followUp ?? "",
  version: v?.version ?? 0,
});
function readUpload(report: Report) {
  const { file } = report;
  return new Promise<{ name: string; data: string }>((resolve, reject) => {
    const reader = new FileReader();
    reader.onerror = () => reject(new Error("Could not open " + file.name));
    reader.onload = () =>
      resolve({ name: filename(report), data: String(reader.result) });
    reader.readAsDataURL(file);
  });
}
export function VisitForm(props: Props) {
  const path = "patients/" + props.p.id + "/draft";
  const draft = useAPI<Draft>(path);
  const { save, error, busy } = useSave();
  const d = draft.data;
  if (!d)
    return (
      <Modal title="Consultation" close={props.close}>
        <Loading state={draft} />
      </Modal>
    );
  if (
    d.version &&
    (d.visitId !== (props.editing?.id || "") ||
      d.fields.version !== (props.editing?.version || 0))
  ) {
    return (
      <Modal title="Another draft exists" close={props.close}>
        <div className="stack">
          <p>
            One draft can be saved per patient. Close and choose Resume draft on
            the profile, or discard this draft to continue.
          </p>
          <strong>
            {date(d.fields.visitedOn)} · {d.fields.complaint}
          </strong>
          <p>{d.fields.treatment}</p>
          <p>{d.fields.advice}</p>
          <p>{d.fields.notes}</p>
          <ErrorBox error={error} />
          <div className="actions end">
            <button className="secondary" onClick={props.close}>
              Keep draft
            </button>
            <button
              className="secondary danger"
              disabled={busy}
              onClick={() =>
                save(async () => {
                  await api(
                    path + "?version=" + d.version,
                    undefined,
                    "DELETE",
                  );
                  draft.reload();
                })
              }
            >
              Discard draft
            </button>
          </div>
        </div>
      </Modal>
    );
  }
  return <Editor {...props} draft={d} />;
}

function Editor({
  p,
  visits,
  editing,
  close,
  done,
  draft,
}: Props & { draft: Draft }) {
  const path = "patients/" + p.id;
  const { busy, error, save, setError } = useSave();
  const tools = useAPI<{ templates: Template[]; suggestions: string[] }>(
    "consultation-tools",
  );
  const [language, setLanguage] = useState("en");
  const [conversation, record] = useState(false);
  const [applied, markApplied] = useState(false);
  const [saved, showDocuments] = useState<Visit>();
  const voice = useVisitVoice(language, conversation || !!saved);
  const [fields, set] = useState<Fields>(() =>
    draft.version ? draft.fields : fresh(editing),
  );
  const [files, attach] = useState<Report[]>([]);
  const [offer, suggest] = useState(false);
  const [name, rename] = useState("");
  const [status, updateStatus] = useState(
    draft.version ? "Draft restored" : "",
  );
  const [failure, warn] = useState("");
  const [discarding, ask] = useState(false);
  const mobile = useMobile();
  const [more, showMore] = useState(false);
  const [sections, setSections] = useState({
    tools: false,
    follow: !!fields.followUp,
    payment: !!fields.totalCharge || !!fields.amountPaid,
    reports: false,
  });
  type Section = keyof typeof sections;
  function expand(section: Section) {
    setSections((old) => ({ ...old, [section]: true }));
  }
  function sectionButton(
    section: Section,
    label: string,
    Icon: typeof Paperclip,
    summary = "",
  ) {
    return (
      mobile && (
        <button
          type="button"
          className={"visit-toggle toggle-" + section}
          aria-label={label}
          aria-expanded={sections[section]}
          onClick={() =>
            setSections((old) => ({ ...old, [section]: !old[section] }))
          }
        >
          <Icon />
          {label}
          {summary && <small>{summary}</small>}
          <ChevronDown />
        </button>
      )
    );
  }
  function revealInvalid(event: FormEvent<HTMLFormElement>) {
    if (!mobile) return;
    // A collapsed panel can still own an invalid native input. Reveal it before
    // the browser focuses the field and displays the validation message.
    const panel = (event.target as HTMLElement).closest<HTMLElement>(
      "[data-panel]",
    )?.dataset.panel as Section | undefined;
    if (panel && !sections[panel]) flushSync(() => expand(panel));
  }
  const version = useRef(draft.version);
  const timer = useRef<number>(0);
  const last = useRef(fields);
  const tail = useRef(Promise.resolve());
  const dirty = useRef(false);
  function persist(snapshot: Fields) {
    if (snapshot === last.current) return tail.current;
    const task = tail.current.then(async () => {
      if (last.current === snapshot) return;
      const result = await api<Draft>(
        path + "/draft",
        {
          visitId: editing?.id || "",
          fields: snapshot,
          version: version.current,
        },
        "PUT",
      );
      version.current = result.version;
      last.current = snapshot;
      warn("");
      if (latest.current === snapshot) {
        updateStatus("Draft saved");
        dirty.current = false;
      }
    });
    tail.current = task.catch((e) => {
      warn("Draft not saved. " + e.message);
      updateStatus("");
    });
    return task;
  }
  const latest = useRef(fields);
  useEffect(() => {
    latest.current = fields;
    if (fields === last.current) return;
    dirty.current = true;
    updateStatus("Saving draft…");
    timer.current = window.setTimeout(() => {
      void persist(fields);
    }, 450);
    return () => clearTimeout(timer.current);
  }, [fields]);
  useEffect(() => {
    function prevent(e: BeforeUnloadEvent) {
      if (dirty.current || files.length || voice.pending) {
        e.preventDefault();
        e.returnValue = true;
      }
    }
    window.addEventListener("beforeunload", prevent);
    return () => window.removeEventListener("beforeunload", prevent);
  }, [files, voice.pending]);
  const mic = {
    voice,
    locked: busy || voice.capturing || conversation,
    language,
    onText: (key: string, value: string) =>
      set((old) => ({ ...old, [key]: value })),
  };
  function change(key: keyof Fields, value: string) {
    set((old) => ({ ...old, [key]: value }));
  }
  function binding(key: keyof Fields) {
    return {
      value: fields[key],
      onChange: (
        e: React.ChangeEvent<
          HTMLInputElement | HTMLTextAreaElement | HTMLSelectElement
        >,
      ) => change(key, e.target.value),
    };
  }
  const previous = visits.find(
    (v) =>
      v.id !== editing?.id && v.treatment && v.visitedOn <= fields.visitedOn,
  );
  function append(values: Partial<Fields>) {
    const next = { ...fields };
    for (const k of ["complaint", "treatment", "advice", "notes"] as const) {
      if (!values[k]) continue;
      if (next[k] === values[k]) continue;
      next[k] = [next[k], values[k]]
        .filter(Boolean)
        .join(k === "complaint" ? " · " : "\n");
      if (next[k].length > 4000) {
        setError("Adding this would exceed the field limit.");
        return;
      }
    }
    setError("");
    set(next);
  }
  function leave() {
    if (busy) return;
    if (
      (files.length || voice.pending) &&
      !window.confirm(
        "Selected reports and unfinished dictation will be lost. Close and keep the text draft?",
      )
    )
      return;
    clearTimeout(timer.current);
    save(async () => {
      await persist(fields);
      close();
    });
  }
  function discard() {
    clearTimeout(timer.current);
    save(async () => {
      await tail.current;
      if (version.current)
        await api(
          path + "/draft?version=" + version.current,
          undefined,
          "DELETE",
        );
      dirty.current = false;
      close();
    });
  }
  function submit(e: FormEvent) {
    e.preventDefault();
    if (busy || voice.pending || discarding || conversation || saved) return;
    const invalid = invalidReports(files);
    if (invalid) {
      expand("reports");
      setError(invalid);
      return;
    }
    if (
      fields.amountPaid &&
      (!fields.totalCharge ||
        Number(fields.amountPaid) > Number(fields.totalCharge))
    ) {
      setError("Amount paid cannot exceed the total charge.");
      expand("payment");
      return;
    }
    clearTimeout(timer.current);
    save(async () => {
      await persist(fields);
      const attachments = await Promise.all(files.map(readUpload));
      const visit = await api<Visit>(
        path + "/visits" + (editing ? "/" + editing.id : ""),
        { ...fields, draftVersion: version.current, attachments },
        editing ? "PUT" : "POST",
      );
      dirty.current = false;
      if (applied) showDocuments(visit);
      else done(offer && fields.followUp >= today() ? fields.followUp : "");
      notify(editing ? "Visit corrected" : "Visit recorded");
    });
  }
  if (saved)
    return (
      <PrescriptionSheet
        p={p}
        v={saved}
        close={() =>
          done(offer && saved.followUp >= today() ? saved.followUp : "")
        }
      />
    );
  const template = tools.data;
  const amount = Number(fields.amountPaid);
  const reminderOffer = fields.followUp >= today() && (
    <label className="check visit-offer">
      <input
        type="checkbox"
        checked={offer}
        onChange={(e) => suggest(e.target.checked)}
      />
      Schedule a reminder after saving · {date(fields.followUp)}
    </label>
  );
  return (
    <Modal
      fullScreen
      title={editing ? "Edit visit" : "Record visit"}
      close={leave}
    >
      <form
        className="stack visit-form"
        onSubmit={submit}
        onInvalidCapture={revealInvalid}
      >
        <div className="between wrap visit-id">
          <strong>
            {p.name} · {patientID(p.number)}
          </strong>
          <small role="status">
            {mobile && failure ? "Draft not saved" : status}
          </small>
          <select
            aria-label="Speech language"
            className="mic-language"
            value={language}
            disabled={busy || voice.capturing}
            onChange={(e) => setLanguage(e.target.value)}
          >
            <option value="en">English (IN)</option>
            <option value="hi">हिन्दी</option>
            <option value="auto">Auto</option>
          </select>
        </div>
        <div className="visit-scroll">
          <div className="voice-mode">
            <select
              aria-label="Dictation mode"
              value={voice.local ? "tiny" : "clinic"}
              disabled={busy || voice.capturing || language === "auto"}
              onChange={(e) => voice.chooseLocal(e.target.value === "tiny")}
            >
              <option value="tiny">TinyASR</option>
              <option value="clinic">Clinic</option>
            </select>
            <small role="status">
              {!voice.local ? (
                language === "auto" ? (
                  "Whisper detects the language on the clinic server."
                ) : (
                  "Clinic sends audio to the clinic server for Whisper transcription."
                )
              ) : voice.state === "ready" ? (
                "TinyASR runs on this device. Check medicine names and doses."
              ) : voice.state === "loading" ? (
                "Loading TinyASR… You can start recording now."
              ) : (
                <>
                  TinyASR unavailable. Choose Clinic for Whisper or{" "}
                  <button
                    type="button"
                    className="link"
                    disabled={busy || voice.capturing}
                    onClick={voice.retry}
                  >
                    Retry TinyASR
                  </button>
                  .
                </>
              )}
            </small>
          </div>
          <button
            type="button"
            className="secondary conversation-entry"
            disabled={busy || voice.pending || discarding}
            onClick={() => record(true)}
          >
            <AudioLines />
            Record conversation
          </button>
          <ErrorBox error={failure} />
          {p.allergies && (
            <div className="notice">Allergies · {p.allergies}</div>
          )}
          <fieldset className="editor-body" disabled={busy}>
            {sectionButton("tools", "Tools", SlidersHorizontal)}
            <div
              className="actions tools-row"
              data-panel="tools"
              data-folded={mobile && !sections.tools}
            >
              <details>
                <summary>Templates</summary>
                <div className="tool-box">
                  <p>Append a template to this visit. Review before saving.</p>
                  {template?.templates.map((t) => (
                    <div className="between" key={t.id}>
                      <button
                        type="button"
                        className="link"
                        onClick={() => append(t)}
                      >
                        {t.name}
                      </button>
                      <button
                        type="button"
                        className="icon danger"
                        aria-label={"Remove template " + t.name}
                        onClick={() => {
                          if (confirm("Delete template " + t.name + "?"))
                            save(async () => {
                              await api(
                                "consultation-tools/" + t.id,
                                undefined,
                                "DELETE",
                              );
                              tools.reload();
                            });
                        }}
                      >
                        <Trash2 />
                      </button>
                    </div>
                  ))}
                  <ErrorBox error={tools.error} />
                  <small>
                    Save the four text fields for reuse. Remove any
                    patient-specific details first.
                  </small>
                  <div className="between">
                    <input
                      aria-label="Template name"
                      maxLength={80}
                      value={name}
                      placeholder="Template name"
                      onChange={(e) => rename(e.target.value)}
                      onKeyDown={(e) => {
                        if (e.key === "Enter") e.preventDefault();
                      }}
                    />
                    <button
                      className="secondary"
                      type="button"
                      disabled={!name.trim() || voice.pending}
                      onClick={() =>
                        save(async () => {
                          const { complaint, treatment, advice, notes } =
                            fields;
                          await api("consultation-tools", {
                            name,
                            complaint,
                            treatment,
                            advice,
                            notes,
                          });
                          rename("");
                          tools.reload();
                        })
                      }
                    >
                      Save template
                    </button>
                  </div>
                </div>
              </details>
              {previous && (
                <button
                  type="button"
                  className="link"
                  title={"From " + date(previous.visitedOn)}
                  onClick={() => append({ treatment: previous.treatment })}
                >
                  Copy previous medicines
                </button>
              )}
              {template?.suggestions.length ? (
                <details>
                  <summary>Frequent medicines</summary>
                  <div className="tool-box">
                    <small>
                      Repeated entries from past visits. Check suitability and
                      dose.
                    </small>
                    {template.suggestions.map((t) => (
                      <button
                        key={t}
                        className="link"
                        type="button"
                        onClick={() => append({ treatment: t })}
                      >
                        {t}
                      </button>
                    ))}
                  </div>
                </details>
              ) : null}
            </div>
            <div className="visit-row visit-start">
              <DateField
                label="Visit date *"
                defaultValue={fields.visitedOn}
                min={p.dob}
                max={today()}
                onChange={(v) => change("visitedOn", v)}
              />
              <VisitMic {...mic} name="complaint" title="Reason for visit">
                <label>
                  Reason for visit *
                  <input
                    name="complaint"
                    {...binding("complaint")}
                    required
                    maxLength={4000}
                    placeholder="Symptoms or follow-up reason"
                  />
                </label>
              </VisitMic>
            </div>
            <div className="visit-row">
              <VisitMic
                {...mic}
                name="treatment"
                title="Treatment and medicines"
              >
                <label>
                  Treatment and medicines
                  <textarea
                    aria-label="Treatment and medicines"
                    name="treatment"
                    maxLength={4000}
                    {...binding("treatment")}
                    placeholder="Treatment, dosage and duration"
                  />
                </label>
              </VisitMic>
              <VisitMic {...mic} name="notes" title="Clinical notes">
                <label>
                  Clinical notes
                  <textarea
                    aria-label="Clinical notes"
                    name="notes"
                    maxLength={4000}
                    {...binding("notes")}
                  />
                </label>
              </VisitMic>
            </div>
            <VisitMic {...mic} name="advice" title="Advice and precautions">
              <label>
                Advice and precautions
                <textarea
                  aria-label="Advice and precautions"
                  name="advice"
                  maxLength={4000}
                  {...binding("advice")}
                />
              </label>
            </VisitMic>
            <div className="visit-row visit-options">
              {sectionButton(
                "follow",
                "Follow-up",
                CalendarClock,
                fields.followUp && date(fields.followUp),
              )}
              <div
                className="visit-panel"
                data-panel="follow"
                data-folded={mobile && !sections.follow}
              >
                <DateField
                  label="Follow-up date"
                  required={false}
                  defaultValue={fields.followUp}
                  min={fields.visitedOn || p.dob}
                  onChange={(v) => change("followUp", v)}
                />
                {mobile && reminderOffer}
              </div>
              {sectionButton(
                "payment",
                "Payment details",
                IndianRupee,
                fields.totalCharge && "₹" + fields.totalCharge,
              )}
              <label
                data-panel="payment"
                data-folded={mobile && !sections.payment}
              >
                Total charge (₹)
                <input
                  {...binding("totalCharge")}
                  placeholder="Amount in rupees"
                  inputMode="decimal"
                  pattern="[0-9]{1,10}([.][0-9]{1,2})?"
                />
              </label>
            </div>
            {!mobile && reminderOffer}
            <div
              className="visit-row visit-payment"
              data-panel="payment"
              data-folded={mobile && !sections.payment}
            >
              <label>
                Amount paid (₹)
                <input
                  {...binding("amountPaid")}
                  inputMode="decimal"
                  pattern="[0-9]{1,10}([.][0-9]{1,2})?"
                  placeholder="Leave blank if unknown"
                  onChange={(e) => {
                    const value = e.target.value;
                    set((old) => ({
                      ...old,
                      amountPaid: value,
                      paymentMethod: Number(value) > 0 ? old.paymentMethod : "",
                    }));
                  }}
                />
              </label>
              <label>
                Payment method
                <select
                  aria-label="Payment method"
                  {...binding("paymentMethod")}
                  required={amount > 0}
                  disabled={!(amount > 0)}
                >
                  <option value="">Choose method</option>
                  {["Cash", "UPI", "Card", "Bank transfer"].map((m) => (
                    <option key={m}>{m}</option>
                  ))}
                </select>
              </label>
            </div>
            {sectionButton(
              "reports",
              "Reports",
              Paperclip,
              files.length ? String(files.length) + " attached" : "",
            )}
            <div
              className="visit-panel"
              data-panel="reports"
              data-folded={mobile && !sections.reports}
            >
              <ReportPicker
                files={files}
                attach={(next) => {
                  if (error && error === invalidReports(files)) setError("");
                  attach(next);
                }}
              />
            </div>
          </fieldset>
          <small>
            Review medicines, doses and payments before saving.
            {editing
              ? " Changes create a revision. Existing reminders stay unchanged."
              : ""}
          </small>
        </div>
        <ErrorBox error={error} />
        {discarding ? (
          <div className="notice between wrap visit-confirm">
            Discard this draft and unsaved changes?
            <div className="actions">
              <button type="button" className="link" onClick={() => ask(false)}>
                Keep editing
              </button>
              <button
                type="button"
                disabled={busy}
                className="link danger"
                onClick={discard}
              >
                Confirm discard
              </button>
            </div>
          </div>
        ) : (
          <div className="actions end visit-save">
            {mobile &&
              (status || failure || draft.version || files.length > 0) && (
                <button
                  type="button"
                  className="icon"
                  aria-label="More visit actions"
                  disabled={busy}
                  aria-expanded={more}
                  onClick={() => showMore(!more)}
                >
                  <Ellipsis />
                </button>
              )}
            {(status || failure || draft.version || files.length > 0) && (
              <button
                type="button"
                className="link danger"
                data-folded={mobile && !more}
                disabled={busy}
                onClick={() => {
                  showMore(false);
                  ask(true);
                }}
              >
                Discard draft
              </button>
            )}
            <button
              type="button"
              className="secondary"
              disabled={busy}
              onClick={leave}
            >
              {status || failure ? "Save & close" : "Cancel"}
            </button>
            <button className="primary" disabled={busy || voice.pending}>
              <Check />
              {editing ? "Save correction" : "Save visit"}
            </button>
          </div>
        )}
      </form>
      {conversation && (
        <Conversation
          patient={p}
          visitedOn={fields.visitedOn}
          language={language}
          existing={fields}
          close={() => record(false)}
          apply={(sections) => {
            set((prev) => ({ ...prev, ...sections }));
            markApplied(true);
            record(false);
            setError("");
            notify("Reviewed text applied. Check the visit before saving.");
          }}
        />
      )}
    </Modal>
  );
}

function VisitFacts({ v }: { v: Visit }) {
  return (
    <>
      {[
        ["Diagnosis", v.diagnosis],
        ["Treatment and medicines", v.treatment],
        ["Advice and precautions", v.advice],
        ["Clinical notes", v.notes],
        ["Follow-up date", v.followUp && date(v.followUp)],
        ["Total charge", v.totalCharge && "₹" + v.totalCharge],
        ["Paid", v.amountPaid && "₹" + v.amountPaid + " " + v.paymentMethod],
        [
          "Balance",
          v.amountPaid &&
            v.totalCharge &&
            "₹" + (Number(v.totalCharge) - Number(v.amountPaid)).toFixed(2),
        ],
      ].map(([name, text]) =>
        text ? (
          <div key={name} className="record">
            <small>{name}</small>
            <p>{text}</p>
          </div>
        ) : null,
      )}
    </>
  );
}
function Versions({ path, close }: { path: string; close: () => void }) {
  const history = useAPI<Visit[]>(path + "/revisions");
  return (
    <Modal title="Revision history" close={close}>
      <div className="stack">
        {history.data ? (
          history.data.map((v) => (
            <section className="card padded" key={v.version}>
              <small>
                Version {v.version} · Saved {date(v.createdAt, true)} IST
              </small>
              <h3>
                {date(v.visitedOn)} · {v.complaint}
              </h3>
              <VisitFacts v={v} />
              {v.attachments?.map((f) => (
                <small key={f.id}>{f.name}</small>
              ))}
            </section>
          ))
        ) : (
          <Loading state={history} />
        )}
      </div>
    </Modal>
  );
}
export function HistoryItem({
  p,
  v,
  first,
  onDelete,
  edit,
}: {
  p: Patient;
  v: Visit;
  first: boolean;
  onDelete?: (v: Visit) => void;
  edit: (v: Visit) => void;
}) {
  const mobile = useMobile();
  const [actions, openActions] = useState(false);
  const [history, show] = useState(false);
  const [sheet, showSheet] = useState(false);
  const [print, prepare] = useState<ClinicProfile>();
  const { busy, error, save } = useSave();
  const path = "patients/" + p.id + "/visits/" + v.id;
  useEffect(() => {
    if (!print) return;
    const finish = () => prepare(undefined);
    window.addEventListener("afterprint", finish);
    const t = setTimeout(() => window.print(), 100);
    return () => {
      clearTimeout(t);
      window.removeEventListener("afterprint", finish);
    };
  }, [print]);
  const billing = !v.totalCharge
    ? ""
    : Number(v.totalCharge) === 0
      ? "No charge"
      : !v.amountPaid
        ? "Payment unknown"
        : Number(v.amountPaid) === 0
          ? "Unpaid"
          : Number(v.amountPaid) < Number(v.totalCharge)
            ? "Part paid"
            : "Paid";
  const revisions = v.version > 1 && (
    <button
      className="link"
      onClick={() => {
        openActions(false);
        show(true);
      }}
    >
      <History />
      Revision history
    </button>
  );
  const printSummary = (
    <button
      className="link"
      disabled={busy}
      onClick={() => {
        openActions(false);
        save(async () => prepare(await api<ClinicProfile>("profile")));
      }}
    >
      <Printer />
      Print summary
    </button>
  );
  const remove = onDelete && (
    <button
      className="link danger"
      onClick={() => {
        openActions(false);
        onDelete(v);
      }}
    >
      <Trash2 />
      Delete visit
    </button>
  );
  return (
    <details open={first} className="visit">
      <summary>
        <div>
          <small>
            {date(v.visitedOn)}
            {v.version > 1 ? " · Corrected" : ""}
          </small>
          <h3>{v.complaint}</h3>
          {mobile && billing && (
            <small className="visit-billing">
              ₹{v.totalCharge} ·{" "}
              <strong className={billing === "Paid" ? "settled" : undefined}>
                {billing}
              </strong>
            </small>
          )}
        </div>
        <ChevronDown />
      </summary>
      <VisitFacts v={v} />
      {v.attachments?.map((f) => (
        <button
          key={f.id}
          className="link report-link"
          disabled={busy}
          onClick={() =>
            save(async () => {
              const res = await fetch("/api/" + path + "/attachments/" + f.id, {
                headers: { "X-Niva": "1" },
              });
              if (!res.ok)
                throw Error(
                  "Could not download this report. Refresh and try again.",
                );
              downloadFile(await res.blob(), f.name);
            })
          }
        >
          <Paperclip />
          {f.name}
        </button>
      ))}
      <ErrorBox error={error} />
      <div className="actions visit-actions">
        {onDelete && (
          <button className="link" onClick={() => edit(v)}>
            <Pencil />
            Edit visit
          </button>
        )}
        {!mobile && revisions}
        {!mobile && printSummary}
        <button
          type="button"
          className="link"
          disabled={busy}
          onClick={() =>
            save(async () =>
              downloadVisitReport(p, v, await api<ClinicProfile>("profile")),
            )
          }
        >
          <FileDown />
          Download visit report PDF
        </button>
        {v.treatment?.trim() && (
          <>
            <button
              className="link"
              disabled={busy}
              onClick={() =>
                save(async () =>
                  generatePrescription(
                    p,
                    v,
                    await api<ClinicProfile>("profile"),
                  ),
                )
              }
            >
              <FileText />
              Prescription PDF
            </button>
            <button
              className="link"
              disabled={busy}
              type="button"
              onClick={() => showSheet(true)}
            >
              <MessageCircle />
              Share on WhatsApp
            </button>
          </>
        )}
        {mobile ? (
          <button
            className="icon"
            aria-label="More visit actions"
            onClick={() => openActions(true)}
          >
            <Ellipsis />
          </button>
        ) : (
          remove
        )}
      </div>
      {mobile && actions && (
        <Modal title="Visit actions" close={() => openActions(false)}>
          <div className="stack visit-more">
            <strong>
              {p.name} · {date(v.visitedOn)}
            </strong>
            {revisions}
            {printSummary}
            {remove}
          </div>
        </Modal>
      )}
      {sheet && (
        <PrescriptionSheet p={p} v={v} close={() => showSheet(false)} />
      )}
      {history && <Versions path={path} close={() => show(false)} />}
      {print &&
        createPortal(
          <article className="printed-visit">
            {print.logo && <img width="65" alt="" src={print.logo} />}
            <h1>{print.clinicName || "Clinic"}</h1>
            <h2>Consultation summary · {date(v.visitedOn)}</h2>
            <p>
              {p.name} · {patientID(p.number)} · DOB {date(p.dob)}
            </p>
            <hr />
            <h3>{v.complaint}</h3>
            <VisitFacts v={v} />
          </article>,
          document.body,
        )}
    </details>
  );
}
