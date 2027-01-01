import { useEffect, useState, type FormEvent } from "react";
import {
  Link,
  useNavigate,
  useParams,
  useSearchParams,
} from "react-router-dom";
import {
  ArchiveRestore,
  ArrowLeft,
  ArrowRight,
  ChevronRight,
  History,
  Ellipsis,
  Mail,
  MessageCircle,
  CalendarClock,
  MapPin,
  Pencil,
  Phone,
  Plus,
  Search,
  Stethoscope,
  Trash2,
  UserRound,
  UsersRound,
} from "lucide-react";
import {
  api,
  useAPI,
  useSave,
  date,
  age,
  today,
  notify,
  patientID,
  type Patient,
  type Fields,
  type Visit,
  type Directory,
  type Profile,
} from "./api";
import { Empty, ErrorBox, Identity, Loading, Modal, Pager } from "./ui";
import { useMobile, useSwipe } from "./mobile";
import {
  PatientTabs,
  MobilePatientRow,
  MobilePayments,
  PatientTotals,
  patientTabs,
} from "./MobilePatients";
import { ReportGallery } from "./ReportGallery";
import { FollowUps } from "./FollowUps";
import { DateField } from "./DateField";
import { VisitForm, HistoryItem, type Draft } from "./Consultation";
import {
  PatientAvatar,
  PatientPhotoField,
  photoUrl,
  preparePhoto,
} from "./PatientPhoto";

export function Patients() {
  const phone = useMobile();
  const swipe = useSwipe(
    () => {
      setArchived(true);
      setPage(1);
    },
    () => {
      setArchived(false);
      setPage(1);
    },
  );
  const [query, setQuery] = useState("");
  const [search, setSearch] = useState("");
  const [page, setPage] = useState(1);
  const [archived, setArchived] = useState(false);
  useEffect(() => {
    const id = setTimeout(() => {
      setSearch(query.trim());
      setPage(1);
    }, 250);
    return () => clearTimeout(id);
  }, [query]);
  const state = useAPI<Directory>(
    "patients?archived=" +
      archived +
      "&page=" +
      page +
      "&q=" +
      encodeURIComponent(search),
  );
  const data = state.data;
  return (
    <>
      <div className="page-title">
        <h1>Patients</h1>
      </div>
      <section
        className={"card padded" + (phone ? " phone-directory" : "")}
        {...swipe}
      >
        <div className="between filters">
          <div className="search">
            <Search />
            <input
              type="search"
              placeholder={
                phone
                  ? "Name, mobile or ID"
                  : "Search name, mobile or patient ID"
              }
              aria-label="Search patients"
              maxLength={120}
              value={query}
              onChange={(e) => setQuery(e.target.value)}
            />
          </div>
          <div className="switch">
            {["Active", "Archived"].map((x, i) => (
              <button
                key={x}
                aria-pressed={archived === !!i}
                onClick={() => {
                  setArchived(!!i);
                  setPage(1);
                }}
              >
                {x}
              </button>
            ))}
          </div>
        </div>
        {data ? (
          data.patients.length ? (
            <>
              {phone ? (
                <div className="phone-list">
                  {data.patients.map((p) => (
                    <MobilePatientRow key={p.id} p={p} />
                  ))}
                </div>
              ) : (
                <div className="table-wrap">
                  <table>
                    <thead>
                      <tr>
                        <th>Patient</th>
                        <th>Age / Gender</th>
                        <th>Mobile</th>
                        <th>Last visit</th>
                        <th>Visits</th>
                        <th></th>
                      </tr>
                    </thead>
                    <tbody>
                      {data.patients.map((p) => (
                        <tr key={p.id}>
                          <td>
                            <Identity {...p} />
                          </td>
                          <td data-label="Age / Gender">
                            {age(p.dob)} / {p.gender}
                          </td>
                          <td data-label="Mobile">{p.phone}</td>
                          <td data-label="Last visit">{date(p.lastVisit)}</td>
                          <td data-label="Visits">{p.visitCount}</td>
                          <td>
                            <Link className="link" to={"/patients/" + p.id}>
                              View profile <ChevronRight />
                            </Link>
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              )}
              <Pager page={page} total={data.total} limit={12} set={setPage} />
            </>
          ) : (
            <Empty
              icon={UsersRound}
              title={
                search
                  ? "No matches"
                  : archived
                    ? "No archived patients"
                    : "No patients yet"
              }
              text={
                search
                  ? "Try a different name, number or patient ID."
                  : archived
                    ? "Archived profiles will appear here."
                    : "Start by registering your first patient."
              }
            >
              {search ? (
                <button className="secondary" onClick={() => setQuery("")}>
                  Clear search
                </button>
              ) : archived ? (
                <button
                  className="secondary"
                  onClick={() => {
                    setArchived(false);
                    setPage(1);
                  }}
                >
                  Show active patients
                </button>
              ) : (
                <Link className="secondary" to="/patients/new">
                  <Plus />
                  Add patient
                </Link>
              )}
            </Empty>
          )
        ) : (
          <Loading state={state} />
        )}
      </section>
    </>
  );
}
const indiaCode = "+91";
function mobileNumber(value: string) {
  const compact = value.replace(/[\s()-]/g, "");
  if (compact.startsWith("+")) return compact;
  // Only strip a dialing prefix when a complete 10-digit number follows it.
  return indiaCode + compact.replace(/^(?:91|0091|0)(?=\d{10}$)/, "");
}
const blank: Fields = {
  name: "",
  phone: indiaCode,
  email: "",
  dob: "",
  gender: "Unspecified",
  address: "",
  bloodGroup: "",
  allergies: "",
  conditions: "",
  treatments: "",
  archived: false,
  smsConsent: false,
  whatsappConsent: false,
};
function editable(p: Patient): Fields {
  return Object.fromEntries(
    Object.keys(blank).map((k) => [k, p[k as keyof Fields]]),
  ) as Fields;
}
export function PatientForm({ patient: p }: { patient?: Patient }) {
  const small = useMobile();
  const [nextStep, selectNext] = useState("");
  const intent = new URLSearchParams(window.location.search);
  const [data, set] = useState<Fields>(() => (p ? editable(p) : blank));
  // Omission preserves the existing photo. An empty string explicitly removes it.
  const [photo, setPhoto] = useState<string>();
  const navigate = useNavigate();
  const back = p ? "/patients/" + p.id : "/patients";
  const { save, busy, error, setError } = useSave();
  const isIndia = data.phone.startsWith(indiaCode);
  const mobile = isIndia ? data.phone.slice(indiaCode.length) : data.phone;
  const mobilePattern = isIndia ? /^\d{10}$/ : /^\+[1-9]\d{7,14}$/;
  const completePhone = mobilePattern.test(mobile) ? data.phone : "";
  const [lookup, changeLookup] = useState("");
  useEffect(() => {
    const id = setTimeout(() => changeLookup(completePhone), 400);
    return () => clearTimeout(id);
  }, [completePhone]);
  const matches = useAPI<Directory>(
    lookup && lookup === completePhone
      ? "patients?q=" + encodeURIComponent(lookup) + "&limit=5"
      : null,
  );
  const duplicates = matches.data?.patients.filter(
    (m) => m.id !== p?.id && m.phone === data.phone,
  );
  function changeMobile(value: string) {
    const phone = mobileNumber(value);
    if (phone !== data.phone) set({ ...data, phone });
  }
  function field(key: keyof Fields) {
    return {
      value: String(data[key]),
      onChange: (
        e: React.ChangeEvent<
          HTMLInputElement | HTMLSelectElement | HTMLTextAreaElement
        >,
      ) => {
        set({ ...data, [key]: e.target.value });
      },
    };
  }
  function submit(e: FormEvent) {
    e.preventDefault();
    save(async () => {
      const saved = await api<Patient>(
        p ? back.slice(1) : "patients",
        {
          ...data,
          ...(p && data.phone !== p.phone
            ? { smsConsent: false, whatsappConsent: false }
            : {}),
          photo,
          updatedAt: p?.updatedAt,
        },
        p ? "PUT" : "POST",
      );
      const params = new URLSearchParams(window.location.search);
      navigate(
        !p &&
          (params.has("walkin") ||
            params.has("appointment") ||
            (small && nextStep === "queue"))
          ? "/appointments?patient=" +
              saved.id +
              (params.has("walkin") || (small && nextStep === "queue")
                ? "&walkin=1"
                : "")
          : "/patients/" +
              saved.id +
              (small && !p && nextStep === "visit" ? "?visit=1" : ""),
        { replace: true },
      );
      notify(
        p
          ? "Patient updated"
          : "Patient registered · " + patientID(saved.number),
      );
    });
  }
  return (
    <>
      <div className="page-title form-title">
        <Link
          className="icon"
          to={back}
          aria-label={p ? "Back to patient profile" : "Back to patients"}
        >
          <ArrowLeft />
        </Link>
        <h1>{p ? "Edit patient" : "Add patient"}</h1>
        {p && <small>{patientID(p.number)}</small>}
      </div>
      <form onSubmit={submit} className="stack">
        <section className="card padded patient-card">
          <div className="patient-info">
            <h2>
              <UserRound />
              Personal details
            </h2>
            <div className="grid-form demographics">
              <label className="contact-field">
                Full name *
                <input
                  required
                  autoComplete="off"
                  maxLength={120}
                  placeholder="Patient’s full name"
                  {...field("name")}
                />
              </label>
              <div className="contact-field phone-field">
                <label htmlFor="patient-mobile">Mobile number *</label>
                <div className="phone-control">
                  {isIndia && (
                    <span
                      id="mobile-prefix"
                      className="phone-prefix"
                      title="India"
                    >
                      {indiaCode}
                    </span>
                  )}
                  <input
                    id="patient-mobile"
                    required
                    type="tel"
                    autoComplete="off"
                    aria-describedby={isIndia ? "mobile-prefix" : undefined}
                    maxLength={24}
                    pattern={mobilePattern.source}
                    title={
                      isIndia
                        ? "Enter a 10-digit mobile number."
                        : "Enter the full number with country code."
                    }
                    placeholder="10-digit number"
                    value={mobile}
                    onChange={(e) => changeMobile(e.target.value)}
                  />
                </div>
              </div>
              {duplicates?.length ? (
                <div className="span notice">
                  This number is also used by{" "}
                  {duplicates.map((m) => (
                    <Link className="link" key={m.id} to={"/patients/" + m.id}>
                      {m.name} ({patientID(m.number)}){" "}
                    </Link>
                  ))}
                  . Check before creating a separate family member’s record.
                </div>
              ) : null}
              <DateField
                label="Date of birth *"
                min="1900-01-01"
                max={today()}
                defaultValue={data.dob}
                onChange={(dob) => set({ ...data, dob })}
              />
              <label>
                Gender
                <select {...field("gender")}>
                  {["Unspecified", "Female", "Male", "Other"].map((g) => (
                    <option key={g}>{g}</option>
                  ))}
                </select>
              </label>
              <label>
                Email address
                <input
                  type="email"
                  placeholder="Optional"
                  maxLength={254}
                  {...field("email")}
                />
              </label>
              <label>
                Blood group
                <select {...field("bloodGroup")}>
                  <option value="">Unknown</option>
                  {["A+", "A-", "B+", "B-", "O+", "O-", "AB+", "AB-"].map(
                    (g) => (
                      <option key={g}>{g}</option>
                    ),
                  )}
                </select>
              </label>
              <label className="address">
                Address
                <input
                  maxLength={1000}
                  placeholder="Street, locality and city"
                  {...field("address")}
                />
              </label>
            </div>
            <PatientPhotoField
              preview={photo ?? photoUrl(p)}
              busy={busy}
              choose={(file) =>
                save(async () => setPhoto(await preparePhoto(file)))
              }
              remove={() => {
                setError("");
                setPhoto("");
              }}
            />
          </div>
          {p &&
            data.phone !== p.phone &&
            (p.whatsappConsent || p.smsConsent) && (
              <small>
                Changing this number cancels scheduled reminders. Record fresh
                permission on the patient profile.
              </small>
            )}
        </section>
        <ErrorBox error={error} />
        {small && !p && !intent.has("appointment") && !intent.has("walkin") && (
          <div className="after-register">
            <label htmlFor="registration-next">After registration</label>
            <select
              id="registration-next"
              value={nextStep}
              onChange={(e) => selectNext(e.target.value)}
            >
              <option value="">Open patient profile</option>
              <option value="visit">Record visit</option>
              <option value="queue">Add to walk-in queue</option>
            </select>
          </div>
        )}
        <div className="actions end registration-actions">
          <Link to={back} className="secondary">
            Cancel
          </Link>
          <button className="primary" disabled={busy}>
            {p
              ? "Save changes"
              : small && nextStep === "visit"
                ? "Register & record visit"
                : small && nextStep === "queue"
                  ? "Register & queue"
                  : "Register patient"}
            <ArrowRight />
          </button>
        </div>
      </form>
    </>
  );
}

function ConsentDialog({
  patient,
  close,
  saved,
}: {
  patient: Patient;
  close: () => void;
  saved: (updated: Patient) => void;
}) {
  const { busy, save, error } = useSave();
  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = new FormData(event.currentTarget);
    const changes = {
      whatsappConsent: form.has("whatsappConsent"),
      smsConsent: form.has("smsConsent"),
    };
    save(async () => {
      const updated = await api<Patient>(
        "patients/" + patient.id,
        { ...editable(patient), ...changes, updatedAt: patient.updatedAt },
        "PUT",
      );
      saved(updated);
      notify("Reminder preferences saved");
    });
  }
  return (
    <Modal title="Manage consent" close={close}>
      <form className="stack" onSubmit={submit}>
        <div>
          <strong>{patient.name}</strong>
          <small>
            {patientID(patient.number)} · {patient.phone}
          </small>
        </div>

        <p>
          Select only the reminder channels this patient approved for this
          number.
        </p>
        <div className="actions">
          <label className="check">
            <input
              type="checkbox"
              name="whatsappConsent"
              defaultChecked={patient.whatsappConsent}
            />
            WhatsApp
          </label>
          <label className="check">
            <input
              type="checkbox"
              name="smsConsent"
              defaultChecked={patient.smsConsent}
            />
            SMS
          </label>
        </div>
        <small>
          Withdrawing permission cancels scheduled reminders on that channel.
        </small>
        <ErrorBox error={error} />
        <div className="actions end">
          <button className="secondary" type="button" onClick={close}>
            Cancel
          </button>
          <button className="primary" disabled={busy}>
            Save consent
          </button>
        </div>
      </form>
    </Modal>
  );
}

function DeletePatientDialog({
  patient,
  visitVersions,
  draftVersion,
  close,
}: {
  patient: Patient;
  visitVersions: number;
  draftVersion: number;
  close: () => void;
}) {
  const navigate = useNavigate();
  const { busy, error, save } = useSave();
  const [confirmation, setConfirmation] = useState("");
  const code = patientID(patient.number);
  const confirmed = confirmation === code;
  function remove() {
    if (!confirmed || busy) return;
    const params = new URLSearchParams({
      updatedAt: patient.updatedAt,
      visitCount: String(patient.visitCount),
      visitVersions: String(visitVersions),
      draftVersion: String(draftVersion),
      confirmation,
    });
    save(async () => {
      setConfirmation("");
      await api("patients/" + patient.id + "?" + params, undefined, "DELETE");
      navigate("/patients", { replace: true });
      notify("Patient deleted");
    });
  }
  return (
    <Modal
      title="Delete patient?"
      close={() => {
        if (!busy) close();
      }}
    >
      <div className="stack delete-patient">
        <div className="record">
          <strong>
            {patient.name} · {code}
          </strong>
          <small>
            {patient.visitCount} {patient.visitCount === 1 ? "visit" : "visits"}
            {draftVersion > 0 && " · Consultation draft"}
          </small>
        </div>
        <p>
          This permanently deletes the patient profile, photo, all visits,
          revisions, payments, reports, drafts, linked reminders and
          appointments.
          <strong className="danger"> This cannot be undone.</strong>
        </p>
        <label>
          Type {code} to confirm
          <input
            type="text"
            autoComplete="off"
            autoCapitalize="characters"
            spellCheck={false}
            disabled={busy}
            value={confirmation}
            onChange={(e) => setConfirmation(e.target.value)}
          />
        </label>
        <ErrorBox error={error} />
        <div className="actions end">
          <button className="secondary" disabled={busy} onClick={close}>
            Keep patient
          </button>
          <button
            className="secondary danger"
            disabled={busy || !confirmed}
            onClick={remove}
          >
            <Trash2 />
            {busy ? "Deleting…" : "Delete patient"}
          </button>
        </div>
      </div>
    </Modal>
  );
}

export function PatientProfile({ edit = false }: { edit?: boolean }) {
  const { id } = useParams();
  const [params, setParams] = useSearchParams();
  const state = useAPI<Profile>("patients/" + id);
  const phone = useMobile();
  const [tab, setTab] = useState(0);
  const swipe = useSwipe(
    () => setTab((i) => Math.min(patientTabs.length - 1, i + 1)),
    () => setTab((i) => Math.max(0, i - 1)),
  );
  useEffect(() => {
    if (!edit && params.get("visit") === "1" && state.data) {
      if (!state.data.patient.archived) startVisit();
      setParams({}, { replace: true });
    }
  }, [edit, params, state.data, setParams]);
  const [dialog, setDialog] = useState("");
  const draft = useAPI<Draft>(edit ? null : "patients/" + id + "/draft");
  const [editing, selectVisit] = useState<Visit>();
  const [reminder, promptReminder] = useState({ date: "", key: 0 });
  function startVisit(v?: Visit) {
    selectVisit(v);
    setTab(0);
    setDialog("visit");
  }
  const [deleting, setDeleting] = useState<Visit>();
  const { busy, error, save, setError } = useSave();
  if (!state.data) return <Loading state={state} />;
  const { patient: p, visits } = state.data;
  if (edit) return <PatientForm patient={p} />;
  const consentRequested = params.get("consent") === "1";
  function closeConsent() {
    setDialog("");
    if (consentRequested) setParams({}, { replace: true });
  }
  function restore() {
    if (!p.archived) return;
    save(async () => {
      await api(
        "patients/" + id,
        { ...editable(p), archived: false, updatedAt: p.updatedAt },
        "PUT",
      );
      state.reload();
      setDialog("");
      notify("Profile restored");
    });
  }
  function deleteVisit(visit: Visit) {
    save(async () => {
      await api(
        "patients/" +
          p.id +
          "/visits/" +
          visit.id +
          "?version=" +
          visit.version,
        undefined,
        "DELETE",
      );
      const remaining = visits.filter((v) => v.id !== visit.id);
      state.replace({
        patient: {
          ...p,
          visitCount: remaining.length,
          lastVisit: remaining[0]?.visitedOn || "",
        },
        visits: remaining,
      });
      setDeleting(undefined);
      notify("Visit deleted");
    });
  }
  const visitVersions = visits.reduce(
    (total, visit) => total + visit.version,
    0,
  );
  const draftVersion = draft.data?.version ?? 0;
  const patientActions = (menu: boolean) => (
    <>
      {p.archived ? (
        <button
          className="secondary"
          onClick={() => {
            setError("");
            setDialog("restore");
          }}
        >
          <ArchiveRestore />
          Restore
        </button>
      ) : (
        <>
          <Link className="secondary" to={"/patients/" + p.id + "/edit"}>
            <Pencil />
            Edit
          </Link>
          {menu ? (
            <button className="secondary" onClick={() => setDialog("consent")}>
              Manage consent
            </button>
          ) : (
            <button className="primary" onClick={() => startVisit()}>
              <Plus />
              Record visit
            </button>
          )}
        </>
      )}
      <button className="secondary danger" onClick={() => setDialog("delete")}>
        <Trash2 />
        Delete patient
      </button>
    </>
  );
  const actions = (
    <div className="actions patient-links">
      <a className="secondary" href={"tel:" + p.phone}>
        <Phone />
        Call
      </a>
      <a
        className="secondary"
        href={"https://wa.me/" + p.phone.replace(/\D/g, "")}
        target="_blank"
        rel="noreferrer"
      >
        <MessageCircle />
        WhatsApp
      </a>
      <Link className="secondary" to={"/appointments?patient=" + p.id}>
        <CalendarClock />
        Appointment
      </Link>
    </div>
  );
  return (
    <div className={phone ? "stack phone-patient" : "stack"}>
      <Link className="back standalone" to="/patients">
        <ArrowLeft />
        Patients
      </Link>
      <section className="card padded between profile">
        <div className="identity">
          <PatientAvatar {...p} large />
          <div>
            <h1>{p.name}</h1>
            <small>
              {patientID(p.number)} · {age(p.dob)} yrs · {p.gender}{" "}
              {p.archived ? " · Archived" : ""}
            </small>
          </div>
        </div>
        {phone ? (
          <button
            className="icon"
            aria-label="More patient actions"
            onClick={() => setDialog("more")}
          >
            <Ellipsis />
          </button>
        ) : (
          <div className="actions">{patientActions(false)}</div>
        )}
      </section>
      {phone && !p.archived && actions}
      {phone && <PatientTotals p={p} visits={visits} />}
      {dialog === "more" && (
        <Modal title="Patient actions" close={() => setDialog("")}>
          <div className="stack">{patientActions(true)}</div>
        </Modal>
      )}
      {dialog === "delete" && (
        <DeletePatientDialog
          key={[
            p.id,
            p.updatedAt,
            p.visitCount,
            visitVersions,
            draftVersion,
          ].join("/")}
          patient={p}
          visitVersions={visitVersions}
          draftVersion={draftVersion}
          close={() => setDialog("")}
        />
      )}
      {!p.archived && draft.data?.version ? (
        <div className="card padded between wrap">
          <div>
            <strong>Consultation draft</strong>
            <small>
              Saved {date(draft.data.updatedAt, true)} ·{" "}
              {draft.data.visitId ? "Correction" : "New visit"}
            </small>
          </div>
          <button
            className="secondary"
            onClick={() =>
              startVisit(visits.find((v) => v.id === draft.data?.visitId))
            }
          >
            Resume draft
          </button>
        </div>
      ) : null}
      {phone && <PatientTabs tab={tab} change={setTab} />}
      <div className="columns profile-grid" {...swipe}>
        {(!phone || tab === 1) && (
          <aside className="stack">
            <section className="card padded stack">
              <h2>
                <UserRound />
                Patient details
              </h2>
              <div className="text-row">
                <Phone />
                {p.phone}
              </div>
              {!phone && !p.archived && actions}
              {p.email && (
                <div className="text-row">
                  <Mail />
                  {p.email}
                </div>
              )}
              {p.address && (
                <div className="text-row">
                  <MapPin />
                  {p.address}
                </div>
              )}
              <div className="between">
                <small>Born</small>
                {date(p.dob)}
              </div>
              <div className="between">
                <small>Blood group</small>
                {p.bloodGroup || "Unknown"}
              </div>
              <div className="between">
                <small>Registered</small>
                {date(p.createdAt)}
              </div>
              <div className="between wrap">
                <small>
                  Reminders ·{" "}
                  {[p.whatsappConsent && "WhatsApp", p.smsConsent && "SMS"]
                    .filter(Boolean)
                    .join(", ") || "Off"}
                </small>
                {!p.archived && (
                  <button className="link" onClick={() => setDialog("consent")}>
                    Manage consent
                  </button>
                )}
              </div>
            </section>
          </aside>
        )}
        {phone && tab === 2 && <ReportGallery p={p} visits={visits} />}
        {phone && tab === 3 && (
          <MobilePayments
            visits={visits}
            edit={p.archived ? undefined : startVisit}
          />
        )}
        <div className={phone && tab > 1 ? "phone-hold" : "stack"}>
          {(!phone || tab === 0) && (
            <section className="card padded">
              <h2>
                <History />
                Visit history <span className="pill">{p.visitCount}</span>
              </h2>
              {visits.length ? (
                visits.map((v, i) => (
                  <HistoryItem
                    p={p}
                    v={v}
                    edit={startVisit}
                    key={v.id}
                    first={!i}
                    onDelete={
                      p.archived
                        ? undefined
                        : (visit) => {
                            setError("");
                            setDeleting(visit);
                          }
                    }
                  />
                ))
              ) : (
                <Empty
                  icon={Stethoscope}
                  title="No visits recorded"
                  text="Save each consultation to build a dated history."
                >
                  {!p.archived && (
                    <button className="secondary" onClick={() => startVisit()}>
                      Start first consultation
                    </button>
                  )}
                </Empty>
              )}
            </section>
          )}
          <div className={phone && tab !== 1 ? "phone-hold" : "direct-content"}>
            <FollowUps
              patient={p}
              suggestedDate={reminder.date}
              key={reminder.key}
            />
          </div>
        </div>
      </div>
      {phone && !p.archived && (
        <div className="visit-launch">
          <button className="primary" onClick={() => startVisit()}>
            <Plus />
            Record visit
          </button>
        </div>
      )}
      {!p.archived && (dialog === "consent" || consentRequested) && (
        <ConsentDialog
          patient={p}
          close={closeConsent}
          saved={(patient) => {
            state.replace({ patient, visits });
            promptReminder((prev) => ({
              date:
                params.has("returnToReminder") &&
                (patient.smsConsent || patient.whatsappConsent)
                  ? prev.date
                  : "",
              key: prev.key + 1,
            }));
            closeConsent();
          }}
        />
      )}
      {dialog === "visit" && (
        <VisitForm
          p={p}
          visits={visits}
          editing={editing}
          close={() => {
            setDialog("");
            draft.reload();
          }}
          done={(suggestion) => {
            if (suggestion) setTab(1);
            setDialog("");
            state.reload();
            draft.reload();
            promptReminder((prev) => ({ date: suggestion, key: prev.key + 1 }));
          }}
        />
      )}
      {deleting && (
        <Modal
          title="Delete visit?"
          close={() => {
            if (!busy) setDeleting(undefined);
          }}
        >
          <div className="stack">
            <div className="record">
              <strong>
                {p.name} · {date(deleting.visitedOn)}
              </strong>
              <p>{deleting.complaint}</p>
            </div>
            <p>
              This permanently deletes the visit, its reports, revisions and
              payments. This cannot be undone. Dashboard totals will update.
              Separately scheduled reminders stay active.
            </p>
            <ErrorBox error={error} />
            <div className="actions end">
              <button
                type="button"
                disabled={busy}
                className="secondary"
                onClick={() => setDeleting(undefined)}
              >
                Keep visit
              </button>
              <button
                type="button"
                disabled={busy}
                className="secondary danger"
                onClick={() => deleteVisit(deleting)}
              >
                <Trash2 />
                Delete visit
              </button>
            </div>
          </div>
        </Modal>
      )}
      {p.archived && dialog === "restore" && (
        <Modal
          title="Restore patient?"
          close={() => {
            if (!busy) setDialog("");
          }}
        >
          <div className="stack">
            <p>
              The profile will return to your active directory. Cancelled
              reminders stay cancelled.
            </p>
            <ErrorBox error={error} />
            <div className="actions end">
              <button
                className="secondary"
                disabled={busy}
                onClick={() => setDialog("")}
              >
                Cancel
              </button>
              <button className="primary" onClick={restore} disabled={busy}>
                Restore profile
              </button>
            </div>
          </div>
        </Modal>
      )}
    </div>
  );
}
