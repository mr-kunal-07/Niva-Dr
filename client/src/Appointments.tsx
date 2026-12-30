import { Fragment, useEffect, useRef, useState, type FormEvent } from "react";
import {
  Link,
  useNavigate,
  useParams,
  useSearchParams,
} from "react-router-dom";
import {
  ArrowLeft,
  Ellipsis,
  Stethoscope,
  CalendarCheck,
  CalendarClock,
  CalendarDays,
  Check,
  CheckCircle2,
  ChevronLeft,
  ChevronRight,
  Clock3,
  Copy,
  Link2,
  MessageCircle,
  Phone,
  Plus,
  RotateCw,
  Search,
  Settings2,
  Trash2,
  UserPlus,
  X,
} from "lucide-react";
import {
  api,
  date,
  notify,
  patientID,
  today,
  useAPI,
  useSave,
  type Directory,
  type Patient,
  type Profile,
} from "./api";
import { Empty, ErrorBox, Loading, Modal } from "./ui";
import { DateField } from "./DateField";
import "./appointments.css";
import { useMobile, useSwipe } from "./mobile";
import "./mobile-appointments.css";

export const statusLabels = {
  scheduled: "Scheduled",
  checked_in: "Checked in",
  waiting: "Waiting",
  in_consultation: "In consultation",
  completed: "Completed",
  cancelled: "Cancelled",
  no_show: "No-show",
};
type Status = keyof typeof statusLabels;
const states = Object.keys(statusLabels) as Status[];
const terminal = ["completed", "cancelled", "no_show"];
export type Appointment = {
  id: string;
  patientId: string;
  name: string;
  number: number;
  phone: string;
  date: string;
  time: string;
  status: Status;
  source: "clinic" | "online" | "walk_in";
  reason: string;
  duration: number;
  version: number;
  whatsappConsent: boolean;
  confirmation?:
    "skipped" | "disabled" | "failed" | "unknown" | "delivered" | "accepted";
};
type Hours = {
  doctorStart?: string;
  doctorEnd?: string;
  open: boolean;
  start: string;
  end: string;
};
type Schedule = {
  duration: number;
  days: Hours[];
  blocked: string[];
  enabled: boolean;
  token: string;
  version: number;
};
type Slots = { slots: string[]; duration: number };
type Confirmation = { date: string; time: string; duration: number };
type View = "Day" | "Week" | "Month";
const views: View[] = ["Day", "Week", "Month"];
const weekdays = [
  "Sunday",
  "Monday",
  "Tuesday",
  "Wednesday",
  "Thursday",
  "Friday",
  "Saturday",
];
const weekday = (day: string) => new Date(day + "T00:00:00Z").getUTCDay();
const dayName = (day: string) => weekdays[weekday(day)];
function shift(day: string, delta: number) {
  return new Date(Date.parse(day + "T00:00:00Z") + delta * 86400000)
    .toISOString()
    .slice(0, 10);
}
function monthStart(day: string, delta = 0) {
  return new Date(Date.UTC(+day.slice(0, 4), +day.slice(5, 7) - 1 + delta, 1))
    .toISOString()
    .slice(0, 10);
}
const monthTitle = (day: string) =>
  new Date(day + "T00:00:00Z").toLocaleDateString("en-IN", {
    month: "long",
    year: "numeric",
    timeZone: "UTC",
  });
export function appointmentTime(time: string) {
  const [hours, mins] = time.split(":");
  return (+hours % 12 || 12) + ":" + mins + " " + (+hours < 12 ? "am" : "pm");
}
export function AppointmentBadge({ status }: { status: Status }) {
  return (
    <span className={"apt-badge apt-" + status}>{statusLabels[status]}</span>
  );
}
function validDay(value: string | null) {
  return value &&
    /^20\d{2}-\d{2}-\d{2}$/.test(value) &&
    Number.isFinite(Date.parse(value)) &&
    shift(value, 0) === value
    ? value
    : today();
}

function ShareLink({ token }: { token: string }) {
  const [copied, setCopied] = useState(false);
  const [copyError, copyWarn] = useState(false);
  const bookingLink = location.origin + "/book/" + token;
  return (
    <>
      {" "}
      <div className="apt-link">
        <input
          aria-label="Patient booking link"
          value={bookingLink}
          readOnly
          onFocus={(e) => e.target.select()}
        />
        <button
          type="button"
          className="secondary"
          onClick={async () => {
            try {
              await navigator.clipboard.writeText(bookingLink);
              setCopied(true);
              copyWarn(false);
            } catch {
              copyWarn(true);
            }
          }}
        >
          {copied ? <Check /> : <Copy />}
          {copied ? "Copied" : "Copy"}
        </button>
      </div>
      <small>
        {copyError ? "Select and copy the booking link manually. " : ""}
        Patients can reserve available slots up to 90 days ahead.
      </small>
      {location.protocol !== "https:" && (
        <div className="notice">
          This local link works on this computer. Set up an HTTPS clinic address
          before sharing it with patients.
        </div>
      )}
    </>
  );
}
function Availability({
  settings,
  close,
  saved,
}: {
  settings: Schedule;
  close: () => void;
  saved: (value: Schedule) => void;
}) {
  const [s, set] = useState(settings);
  const [blocked, block] = useState("");
  const [key, bump] = useState(0);
  const [rotate, requestRotation] = useState(false);
  const { busy, save, error, setError } = useSave();
  const dirty = s !== settings || rotate;

  function changeDay(i: number, patch: Partial<Hours>) {
    set({
      ...s,
      days: s.days.map((d, n) => (i === n ? { ...d, ...patch } : d)),
    });
  }
  function submit(e: FormEvent) {
    e.preventDefault();
    if (blocked)
      return setError("Add or clear the unavailable date before saving.");
    if (s.days.some((d) => d.open && d.end <= d.start))
      return setError("Closing time must be after opening time.");
    save(async () => {
      saved(
        await api<Schedule>("appointments/settings", { ...s, rotate }, "PUT"),
      );
      notify("Availability saved");
    });
  }
  function addBlock() {
    if (!blocked || blocked < today() || s.blocked.includes(blocked)) return;
    set({ ...s, blocked: [...s.blocked, blocked].sort() });
    setError("");
    block("");
    bump(key + 1);
  }
  function dismiss() {
    if (
      !busy &&
      (!(dirty || blocked) || confirm("Discard unsaved availability changes?"))
    )
      close();
  }
  return (
    <Modal title="Doctor availability" close={dismiss}>
      <form className="stack apt-settings" onSubmit={submit}>
        <div className="between">
          <h3>
            Clinic hours <small>India time (IST)</small>
          </h3>
          <label>
            Consultation (minutes)
            <input
              required
              type="number"
              min={5}
              max={180}
              value={s.duration || ""}
              onChange={(e) => set({ ...s, duration: +e.target.value })}
            />
          </label>
        </div>
        <div>
          {s.days.map((d, i) => (
            <div key={i} className="apt-hours">
              <label>
                <input
                  type="checkbox"
                  checked={d.open}
                  onChange={(e) =>
                    changeDay(i, {
                      open: e.target.checked,
                      doctorStart: undefined,
                      doctorEnd: undefined,
                    })
                  }
                />
                {weekdays[i]}
              </label>
              {d.open ? (
                <>
                  <input
                    type="time"
                    required
                    aria-label={weekdays[i] + " opens"}
                    value={d.start}
                    onChange={(e) => changeDay(i, { start: e.target.value })}
                  />
                  <input
                    type="time"
                    required
                    aria-label={weekdays[i] + " closes"}
                    value={d.end}
                    onChange={(e) => changeDay(i, { end: e.target.value })}
                  />
                </>
              ) : (
                <small>Closed</small>
              )}
            </div>
          ))}
        </div>
        <details
          className="doctor-hours"
          open={settings.days.some((d) => d.doctorStart)}
        >
          <summary>Doctor hours</summary>
          <small>
            By default the doctor is available throughout clinic hours. Select a
            day to set a shorter appointment window.
          </small>
          {s.days.map(
            (d, i) =>
              d.open && (
                <div key={i} className="apt-hours">
                  <label>
                    <input
                      type="checkbox"
                      aria-label={weekdays[i] + " custom doctor hours"}
                      checked={d.doctorStart !== undefined}
                      onChange={(e) =>
                        changeDay(
                          i,
                          e.target.checked
                            ? { doctorStart: d.start, doctorEnd: d.end }
                            : { doctorStart: undefined, doctorEnd: undefined },
                        )
                      }
                    />
                    {weekdays[i]}
                  </label>
                  {d.doctorStart !== undefined ? (
                    <>
                      <input
                        type="time"
                        required
                        aria-label={weekdays[i] + " doctor starts"}
                        min={d.start}
                        max={d.end}
                        value={d.doctorStart}
                        onChange={(e) =>
                          changeDay(i, { doctorStart: e.target.value })
                        }
                      />
                      <input
                        type="time"
                        required
                        aria-label={weekdays[i] + " doctor ends"}
                        min={d.start}
                        max={d.end}
                        value={d.doctorEnd}
                        onChange={(e) =>
                          changeDay(i, { doctorEnd: e.target.value })
                        }
                      />
                    </>
                  ) : (
                    <small>Clinic hours</small>
                  )}
                </div>
              ),
          )}
        </details>
        <div className="apt-block">
          <DateField
            key={key}
            label="Holiday or unavailable date"
            min={today()}
            defaultValue=""
            required={false}
            onChange={block}
          />
          <button
            className="secondary"
            type="button"
            onClick={addBlock}
            disabled={
              !blocked || blocked < today() || s.blocked.includes(blocked)
            }
          >
            Block date
          </button>
        </div>
        {s.blocked.length > 0 && (
          <div className="apt-dates">
            {s.blocked.map((day) => (
              <button
                key={day}
                type="button"
                className="secondary"
                aria-label={"Remove " + date(day)}
                onClick={() =>
                  set({ ...s, blocked: s.blocked.filter((d) => d !== day) })
                }
              >
                {date(day)} <X />
              </button>
            ))}
          </div>
        )}
        <label className="apt-enable">
          <input
            type="checkbox"
            checked={s.enabled}
            onChange={(e) => set({ ...s, enabled: e.target.checked })}
          />
          Allow patient self-booking
        </label>
        {s.enabled && (
          <>
            {s.token && !rotate ? (
              <>
                <ShareLink token={s.token} />
                <button
                  type="button"
                  className="link danger"
                  onClick={() => requestRotation(true)}
                >
                  <RotateCw />
                  Replace booking link
                </button>
              </>
            ) : (
              <small>
                {rotate ? "Saving will invalidate the previous link. " : ""}Save
                to generate a booking link, then reopen availability to copy it.
              </small>
            )}
          </>
        )}
        <ErrorBox error={error} />
        <div className="actions end">
          <button type="button" className="secondary" onClick={dismiss}>
            Close
          </button>
          <button disabled={busy || !dirty} className="primary">
            Save availability
          </button>
        </div>
      </form>
    </Modal>
  );
}

type Person = Pick<Patient, "id" | "name" | "phone" | "number">;
function PatientPicker({
  choose,
  walkIn,
  linking,
}: {
  choose: (p: Person) => void;
  walkIn: boolean;
  linking: boolean;
}) {
  const [search, set] = useState("");
  const [query, setQuery] = useState("");
  useEffect(() => {
    const t = setTimeout(() => setQuery(search), 200);
    return () => clearTimeout(t);
  }, [search]);
  const list = useAPI<Directory>(
    "patients?limit=6&q=" + encodeURIComponent(query),
  );
  return (
    <div className="stack apt-picker">
      {linking && (
        <div className="notice">
          Confirm the patient's identity before linking this booking. A phone
          number can be shared.
        </div>
      )}
      <div className="search">
        <Search />
        <input
          type="search"
          aria-label="Find patient"
          placeholder="Search name, mobile or patient ID"
          maxLength={120}
          value={search}
          onChange={(e) => set(e.target.value)}
        />
      </div>
      {list.data ? (
        <div>
          {list.data.patients.map((p) => (
            <button
              key={p.id}
              disabled={search !== query}
              type="button"
              className="line-item"
              onClick={() => choose(p)}
            >
              <div>
                <strong>{p.name}</strong>
                <small>
                  {patientID(p.number)} · {p.phone}
                </small>
              </div>
              <ChevronRight />
            </button>
          ))}
          {!list.data.total && <p>No matching patient.</p>}
        </div>
      ) : (
        <Loading state={list} />
      )}
      <Link
        className="secondary"
        to={
          linking
            ? "/patients/new"
            : "/patients/new?" + (walkIn ? "walkin" : "appointment") + "=1"
        }
        target={linking ? "_blank" : undefined}
        rel="noopener"
      >
        <UserPlus />
        Register new patient{linking ? " in a new tab" : ""}
      </Link>
    </div>
  );
}

const partOfDay = (slot: string) =>
  slot < "12:00" ? "Morning" : slot < "17:00" ? "Afternoon" : "Evening";
function MobileSlots({
  times,
  time,
  pick,
}: {
  times: string[];
  time: string;
  pick: (value: string) => void;
}) {
  const [part, change] = useState(() => partOfDay(time || times[0]));
  const [expanded, expand] = useState(false);
  const groups = ["Morning", "Afternoon", "Evening"].filter((g) =>
    times.some((slot) => partOfDay(slot) === g),
  );
  const shown = groups.includes(part) ? part : groups[0];
  const slots = times.filter((slot) => partOfDay(slot) === shown);
  const collapsed = !expanded && slots.indexOf(time) < 6;
  return (
    <>
      <div className="switch apt-parts">
        {groups.map((group) => (
          <button
            type="button"
            key={group}
            aria-pressed={shown === group}
            onClick={() => {
              if (group !== shown) {
                change(group);
                expand(false);
                pick("");
              }
            }}
          >
            {group}
          </button>
        ))}
      </div>
      <div className="apt-slots">
        {(collapsed ? slots.slice(0, 6) : slots).map((slot) => (
          <button
            className="secondary"
            key={slot}
            type="button"
            aria-pressed={time === slot}
            onClick={() => pick(slot)}
          >
            {appointmentTime(slot)}
          </button>
        ))}
      </div>
      {slots.length > 6 && (
        <button
          className="link apt-show"
          type="button"
          aria-expanded={!collapsed}
          onClick={() => expand(collapsed)}
          disabled={slots.indexOf(time) >= 6}
        >
          {slots.indexOf(time) >= 6
            ? "Selected " + appointmentTime(time)
            : collapsed
              ? "Show more times (" + (slots.length - 6) + ")"
              : "Show fewer times"}
        </button>
      )}
    </>
  );
}
function SlotPicker({
  slots,
  time,
  pick,
}: {
  slots: Slots;
  time: string;
  pick: (v: string) => void;
}) {
  const mobile = useMobile();
  if (!slots.slots.length)
    return <div className="notice">No times available. Try another date.</div>;
  return (
    <div>
      <div className="between">
        <strong>Available times</strong>
        <small>{slots.duration} min · IST</small>
      </div>
      {mobile ? (
        <MobileSlots times={slots.slots} time={time} pick={pick} />
      ) : (
        <div className="apt-slots">
          {slots.slots.map((v) => (
            <button
              key={v}
              type="button"
              className="secondary"
              aria-pressed={v === time}
              onClick={() => pick(v)}
            >
              {appointmentTime(v)}
            </button>
          ))}
        </div>
      )}
    </div>
  );
}

function Confirmed({
  item,
  walkIn = false,
}: {
  item: Confirmation;
  walkIn?: boolean;
}) {
  return (
    <div role="status" className="apt-confirm">
      <CheckCircle2 />
      <div>
        <h2>{walkIn ? "Walk-in registered" : "Appointment confirmed"}</h2>
        <span>
          {dayName(item.date)}, {date(item.date)} · {appointmentTime(item.time)}{" "}
          IST
        </span>
        <small>
          {walkIn
            ? "Added to the waiting queue"
            : item.duration + " minute consultation"}
        </small>
      </div>
    </div>
  );
}

export function PublicBooking() {
  const { token } = useParams();
  const path =
    "book/" + (token && /^[\w-]{43}$/.test(token) ? token : "invalid");
  const [day, setDay] = useState(today());
  const [time, pick] = useState("");
  const [name, setName] = useState("");
  const [phone, setPhone] = useState("");
  const [confirmed, confirmBooking] = useState<Confirmation>();
  const slots = useAPI<Slots & { clinicName: string }>(
    day >= today() && day <= today(90) ? path + "?date=" + day : null,
  );
  const [clinicName, setNameOfClinic] = useState("");
  useEffect(() => {
    if (slots.data) setNameOfClinic(slots.data.clinicName);
  }, [slots.data]);
  const { busy, save, error, setError } = useSave();
  function submit(e: FormEvent) {
    e.preventDefault();
    if (!slots.data?.slots.includes(time)) return;
    save(async () => {
      try {
        const saved = await api<Confirmation>(path, {
          name: name.trim(),
          phone: "+91" + phone,
          date: day,
          time,
        });
        confirmBooking(saved);
      } catch (err) {
        slots.reload();
        pick("");
        throw err;
      }
    });
  }
  return (
    <main className="apt-public">
      <section className="card padded stack">
        <div className="apt-public-heading">
          <CalendarClock />
          <h1>{clinicName || "Clinic appointments"}</h1>
        </div>
        {confirmed ? (
          <Confirmed item={confirmed} />
        ) : (
          <form onSubmit={submit} className="stack">
            <h2>Book an appointment</h2>
            <DateField
              label="Appointment date"
              min={today()}
              max={today(90)}
              defaultValue={day}
              onChange={(d) => {
                setDay(d);
                pick("");
                setError("");
              }}
            />
            {day >= today() && day <= today(90) ? (
              slots.data ? (
                <SlotPicker slots={slots.data} time={time} pick={pick} />
              ) : (
                <Loading state={slots} />
              )
            ) : (
              <small>Select a date within the next 90 days.</small>
            )}
            {slots.data && (
              <>
                <label>
                  Full name
                  <input
                    required
                    autoComplete="name"
                    maxLength={120}
                    value={name}
                    onChange={(e) => setName(e.target.value)}
                  />
                </label>
                <div className="phone-field">
                  <label htmlFor="apt-phone">Mobile number</label>
                  <div className="phone-control">
                    <span className="phone-prefix">+91</span>
                    <input
                      required
                      type="tel"
                      autoComplete="tel-national"
                      id="apt-phone"
                      pattern="[6-9][0-9]{9}"
                      title="Enter a valid 10-digit Indian mobile number"
                      placeholder="10-digit number"
                      value={phone}
                      onChange={(e) =>
                        setPhone(
                          e.target.value
                            .replace(/\D/g, "")
                            .replace(/^91(?=\d{10}$)/, ""),
                        )
                      }
                    />
                  </div>
                </div>
                <small>
                  Your name and mobile number will be shared with the clinic to
                  manage your appointment.
                </small>
              </>
            )}
            <ErrorBox error={error} />
            <button
              className="primary"
              disabled={
                busy || !slots.data?.slots.includes(time) || !name.trim()
              }
            >
              <CalendarCheck />
              {busy ? "Booking…" : "Confirm booking"}
            </button>
          </form>
        )}
      </section>
    </main>
  );
}

type Action =
  | { kind: "new" | "walk-in"; patient?: Person }
  | { kind: "detail"; item: Appointment };
function canBegin(a: Appointment) {
  return a.date === today() && !!a.patientId && !terminal.includes(a.status);
}
function useStartVisit() {
  const navigate = useNavigate();
  const mounted = useRef(true);
  useEffect(() => {
    mounted.current = true;
    return () => {
      mounted.current = false;
    };
  }, []);
  return async (a: Appointment) => {
    if (!canBegin(a)) throw new Error("Select a linked appointment for today.");
    if (a.status !== "in_consultation") {
      await api<Appointment>(
        "appointments/" + a.id,
        { version: a.version, status: "in_consultation" },
        "PATCH",
      );
    }
    if (mounted.current) navigate("/patients/" + a.patientId + "?visit=1");
  };
}
function Booking({
  action,
  start,
  close,
  onUpdate,
}: {
  action: Action;
  start: string;
  close: () => void;
  onUpdate: (a: Appointment) => void;
}) {
  const mobile = useMobile();
  const startVisit = useStartVisit();
  const [item, setItem] = useState(
    action.kind === "detail" ? action.item : undefined,
  );
  const [mode, change] = useState<
    "new" | "walk-in" | "detail" | "move" | "link" | "cancel" | "confirmed"
  >(action.kind);
  const [person, select] = useState(
    action.kind === "detail" ? undefined : action.patient,
  );
  const firstDay = start < today() || start > today(365) ? today() : start;
  const [day, setDay] = useState(firstDay);
  const [time, pick] = useState("");
  const [reason, setReason] = useState("");
  const [status, setStatus] = useState<Status>(item?.status || "scheduled");
  const { busy, error, save, setError } = useSave();
  const calendar = mode === "move" || mode === "new";
  const slots = useAPI<Slots>(
    calendar && (person || item) && day >= today() && day <= today(365)
      ? "appointments/slots?date=" + day + (item ? "&exclude=" + item.id : "")
      : null,
  );
  const titles = {
    detail: "Appointment details",
    new: "Book appointment",
    "walk-in": "Register walk-in",
    move: "Reschedule appointment",
    cancel: "Cancel appointment",
    link: "Link patient",
    confirmed: "Booking details",
  };
  const walkIn = mode === "walk-in";
  function back() {
    setError("");
    select(undefined);
    pick("");
    setStatus(item!.status);
    change("detail");
  }
  function submit(e: FormEvent) {
    e.preventDefault();
    if (calendar && !slots.data?.slots.includes(time)) return;
    const payload =
      mode === "move"
        ? { date: day, time }
        : mode === "link"
          ? { patientId: person?.id }
          : { status: mode === "cancel" ? "cancelled" : status };
    save(async () => {
      let result: Appointment;
      try {
        result = item
          ? await api<Appointment>(
              "appointments/" + item.id,
              { version: item.version, ...payload },
              "PATCH",
            )
          : await api<Appointment>("appointments", {
              patientId: person!.id,
              reason: reason.trim(),
              ...(walkIn ? { walkIn: true } : { date: day, time }),
            });
      } catch (err) {
        if (calendar) {
          slots.reload();
          pick("");
        }
        throw err;
      }
      onUpdate(result);
      if (calendar || walkIn) {
        setItem(result);
        change("confirmed");
      } else {
        notify(
          mode === "link"
            ? "Patient linked"
            : mode === "cancel"
              ? "Appointment cancelled"
              : "Status updated",
        );
        close();
      }
    });
  }
  const final = item && terminal.includes(item.status);
  const clearPatient = () => {
    select(undefined);
    setError("");
    setReason("");
    pick("");
  };
  const closeIfReady = () => {
    if (!busy) close();
  };
  const showPicker = !person && (!item || mode === "link");
  return (
    <Modal title={titles[mode]} close={closeIfReady}>
      {showPicker ? (
        <PatientPicker
          choose={select}
          walkIn={walkIn}
          linking={mode === "link"}
        />
      ) : mode === "confirmed" && item ? (
        <div className="stack">
          <strong>{item.name}</strong>
          <Confirmed item={item} walkIn={item.source === "walk_in"} />
          {item.confirmation && (
            <small>
              {
                {
                  disabled: "Automatic WhatsApp confirmation is off.",
                  skipped:
                    "No automated message was sent. Check the patient’s contact and consent.",
                  failed: "The provider rejected the WhatsApp confirmation.",
                  unknown:
                    "WhatsApp delivery is uncertain. Check the provider log before sending again.",
                  accepted: "The WhatsApp provider accepted the confirmation.",
                  delivered: "WhatsApp confirmation delivered.",
                }[item.confirmation]
              }
            </small>
          )}
          <div className="actions end">
            {item.whatsappConsent &&
              item.source !== "walk_in" &&
              (item.confirmation === "disabled" ||
                item.confirmation === "failed") && (
                <a
                  className="secondary"
                  href={
                    "https://wa.me/" +
                    item.phone.replace(/\D/g, "") +
                    "?text=" +
                    encodeURIComponent(
                      "Your appointment is confirmed for " +
                        date(item.date) +
                        " at " +
                        appointmentTime(item.time) +
                        " IST.",
                    )
                  }
                  target="_blank"
                  rel="noreferrer"
                >
                  <MessageCircle />
                  WhatsApp draft
                </a>
              )}
            <button type="button" className="primary" onClick={close}>
              Done
            </button>
          </div>
        </div>
      ) : (
        <form className="stack" onSubmit={submit}>
          {item && (
            <>
              <div className="between wrap">
                <div>
                  <strong>{item.name}</strong>
                  <small>
                    {item.number ? patientID(item.number) + " · " : ""}
                    {item.phone}
                  </small>
                </div>
                <AppointmentBadge status={item.status} />
              </div>
              <p>
                {date(item.date)} · {appointmentTime(item.time)} IST ·{" "}
                {item.duration} min
              </p>
              {item.reason && <p className="apt-text">{item.reason}</p>}
              {mode === "detail" && (
                <>
                  <div className="actions">
                    <a href={"tel:" + item.phone} className="secondary">
                      <Phone />
                      Call
                    </a>
                    {item.patientId ? (
                      <Link
                        className="secondary"
                        to={"/patients/" + item.patientId}
                      >
                        View patient
                        <ChevronRight />
                      </Link>
                    ) : (
                      item.status !== "cancelled" && (
                        <button
                          className="secondary"
                          type="button"
                          onClick={() => change("link")}
                        >
                          <Link2 />
                          Link patient
                        </button>
                      )
                    )}
                  </div>
                  {mobile && canBegin(item) && (
                    <button
                      type="button"
                      disabled={busy || status !== item.status}
                      className="primary"
                      onClick={() => save(() => startVisit(item))}
                    >
                      <Stethoscope />
                      {item.status === "in_consultation"
                        ? "Open consultation"
                        : "Start consultation"}
                    </button>
                  )}
                  {!final && (
                    <>
                      {item.date <= today() && (
                        <>
                          <label>
                            Appointment status
                            <select
                              aria-label="Appointment status"
                              value={status}
                              onChange={(e) =>
                                setStatus(e.target.value as Status)
                              }
                            >
                              {states
                                .filter((v) => v !== "cancelled")
                                .map((v) => (
                                  <option value={v} key={v}>
                                    {statusLabels[v]}
                                  </option>
                                ))}
                            </select>
                          </label>
                          {terminal.includes(status) && (
                            <small>
                              This closes the appointment. You cannot change its
                              status again.
                            </small>
                          )}
                        </>
                      )}
                      <div className="between wrap">
                        <button
                          type="button"
                          className="link danger"
                          onClick={() => change("cancel")}
                          disabled={busy}
                        >
                          <Trash2 />
                          Cancel appointment
                        </button>
                        {item.status !== "in_consultation" && (
                          <button
                            className="secondary"
                            type="button"
                            onClick={() => {
                              setDay(firstDay);
                              change("move");
                              pick("");
                              setError("");
                            }}
                            disabled={busy}
                          >
                            Reschedule
                          </button>
                        )}
                      </div>
                    </>
                  )}
                </>
              )}
              {mode === "cancel" && (
                <div className="notice">
                  Cancel this appointment? This cannot be undone.
                </div>
              )}
            </>
          )}
          {person && (
            <div className="between">
              <div>
                <strong>
                  {mode === "link" ? "Link to " : ""}
                  {person.name}
                </strong>
                <small>
                  {patientID(person.number)} · {person.phone}
                </small>
              </div>
              <button
                className="link"
                type="button"
                onClick={clearPatient}
                disabled={busy}
              >
                Change
              </button>
            </div>
          )}
          {walkIn && (
            <p>
              The patient will join today's waiting queue immediately, including
              outside regular clinic hours.
            </p>
          )}
          {calendar && (
            <>
              <DateField
                label="Appointment date"
                min={today()}
                max={today(365)}
                defaultValue={day}
                onChange={(d) => {
                  setDay(d);
                  pick("");
                  setError("");
                }}
              />
              {day >= today() && day <= today(365) ? (
                slots.data ? (
                  <SlotPicker slots={slots.data} time={time} pick={pick} />
                ) : (
                  <Loading state={slots} />
                )
              ) : (
                <small>Select a date within the next 365 days.</small>
              )}
            </>
          )}
          {!item && (
            <label>
              Reason for appointment
              <textarea
                maxLength={500}
                rows={2}
                value={reason}
                onChange={(e) => setReason(e.target.value)}
              />
            </label>
          )}
          <ErrorBox error={error} />
          <div className="actions end">
            {item && mode !== "detail" ? (
              <button
                className="secondary"
                type="button"
                onClick={back}
                disabled={busy}
              >
                <ArrowLeft />
                Back
              </button>
            ) : (
              <button
                type="button"
                className="secondary"
                onClick={closeIfReady}
              >
                Close
              </button>
            )}
            {(mode !== "detail" ||
              (!final && item && item.date <= today())) && (
              <button
                className={mode === "cancel" ? "secondary danger" : "primary"}
                disabled={
                  busy ||
                  (calendar &&
                    (!slots.data?.slots.includes(time) ||
                      (item?.date === day && item.time === time))) ||
                  (mode === "detail" && status === item?.status)
                }
              >
                {busy
                  ? "Saving…"
                  : mode === "cancel"
                    ? "Confirm cancellation"
                    : mode === "link"
                      ? "Confirm link"
                      : mode === "move"
                        ? "Save changes"
                        : mode === "detail"
                          ? "Save status"
                          : walkIn
                            ? "Add to queue"
                            : "Confirm booking"}
              </button>
            )}
          </div>
        </form>
      )}
    </Modal>
  );
}

function span(day: string, view: View) {
  const month = view === "Month";
  const from = month
    ? monthStart(day)
    : view === "Week"
      ? shift(day, -((weekday(day) + 6) % 7))
      : day;
  const to = month
    ? shift(monthStart(day, 1), -1)
    : view === "Week"
      ? shift(from, 6)
      : day;
  return { from, to };
}
function Calendar({
  day,
  view,
  items,
  settings,
  select,
}: {
  day: string;
  view: View;
  items: Appointment[];
  settings?: Schedule;
  select: (v: string) => void;
}) {
  const { from, to } = span(day, view);
  const leading = (weekday(from) + 6) % 7;
  const length = 1 + Math.round((Date.parse(to) - Date.parse(from)) / 86400000);
  return (
    <div className={"apt-grid " + (view === "Week" ? "apt-week" : "apt-month")}>
      {[...weekdays.slice(1), weekdays[0]].map((d) => (
        <strong key={d}>{d.slice(0, 3)}</strong>
      ))}
      {Array.from({ length: leading }, (_, i) => (
        <div key={i} />
      ))}
      {Array.from({ length }, (_, i) => {
        const d = shift(from, i);
        const list = items.filter((item) => item.date === d);
        const open =
          !settings ||
          (settings.days[weekday(d)].open && !settings.blocked.includes(d));
        return (
          <button
            key={d}
            type="button"
            className={!open ? "apt-closed" : ""}
            aria-label={
              date(d) +
              ", " +
              list.length +
              " appointments" +
              (open ? "" : ", closed")
            }
            aria-pressed={day === d}
            aria-current={d === today() ? "date" : undefined}
            onClick={() => select(d)}
          >
            <b>{Number(d.slice(-2))}</b>
            {list.length ? (
              <>
                <span className="apt-tally">{list.length}</span>
                <span className="apt-preview">
                  {list.slice(0, view === "Week" ? 4 : 1).map((a) => (
                    <span key={a.id} className={"apt-" + a.status}>
                      {a.time} {a.name}
                    </span>
                  ))}
                </span>
              </>
            ) : (
              !open && <small>Closed</small>
            )}
          </button>
        );
      })}
    </div>
  );
}

function PhoneAgendaActions({
  a,
  reload,
}: {
  a: Appointment;
  reload: () => void;
}) {
  const { save, error, busy } = useSave();
  const startVisit = useStartVisit();
  if (!canBegin(a)) return null;
  const wait = Math.max(
    0,
    Math.floor(
      (Date.now() - Date.parse(a.date + "T" + a.time + ":00+05:30")) / 60000,
    ),
  );
  return (
    <div className="apt-quick">
      {a.source === "walk_in" && a.status === "waiting" && (
        <small>{wait} min waiting</small>
      )}
      {a.status === "scheduled" && (
        <button
          type="button"
          className="link"
          disabled={busy}
          onClick={() =>
            save(async () => {
              await api(
                "appointments/" + a.id,
                { version: a.version, status: "checked_in" },
                "PATCH",
              );
              reload();
            })
          }
        >
          Check in
        </button>
      )}
      <button
        type="button"
        className="link"
        disabled={busy}
        onClick={() => save(() => startVisit(a))}
      >
        <Stethoscope />
        {a.status === "in_consultation"
          ? "Open consultation"
          : "Start consultation"}
      </button>
      <ErrorBox error={error} />
    </div>
  );
}
function JumpToDay({
  day,
  select,
  close,
}: {
  day: string;
  select: (v: string) => void;
  close: () => void;
}) {
  const [value, set] = useState(day);
  return (
    <Modal title="Go to date" close={close}>
      <form
        className="stack"
        onSubmit={(e) => {
          e.preventDefault();
          if (value) {
            select(value);
            close();
          }
        }}
      >
        <DateField
          label="Calendar date"
          defaultValue={day}
          min="2000-01-01"
          max="2099-12-31"
          onChange={set}
        />
        <button className="primary" disabled={!value}>
          Show day
        </button>
      </form>
    </Modal>
  );
}
export function Appointments() {
  const mobile = useMobile();
  const [more, showMore] = useState(false);
  const [jumping, askDay] = useState(false);
  const [query, setQuery] = useSearchParams();
  const id = query.get("patient");
  const patient = id && /^[0-9a-f-]{36}$/i.test(id) ? id : null;
  const requested = query.get("appointment");
  const [day, setDay] = useState(() => validDay(query.get("date")));
  const [view, setView] = useState<View>("Day");
  const [action, show] = useState<Action>();
  const [editing, edit] = useState(false);
  const [share, showShare] = useState(false);
  const [filter, choose] = useState("");
  const { from, to } = span(day, view);
  const list = useAPI<{ appointments: Appointment[] }>(
    "appointments?from=" + from + "&to=" + to,
  );
  const schedule = useAPI<Schedule>("appointments/settings");
  const identity = useAPI<Profile>(
    patient ? "patients/" + encodeURIComponent(patient) : null,
  );
  useEffect(() => {
    const timer = setInterval(() => {
      if (document.visibilityState === "visible" && !editing && !action)
        list.reload();
    }, 30000);
    return () => clearInterval(timer);
  }, [list.reload, editing, action]);
  useEffect(() => {
    if (patient && identity.data) {
      const p = identity.data.patient;
      if (!p.archived)
        show({ kind: query.has("walkin") ? "walk-in" : "new", patient: p });
      else notify("Restore the archived patient to book an appointment.");
      setQuery({}, { replace: true });
    } else if (mobile && !id && !requested && query.get("walkin") === "1") {
      show({ kind: "walk-in" });
      setQuery({}, { replace: true });
    } else if (requested && list.data) {
      const item = list.data.appointments.find((a) => a.id === requested);
      if (item) show({ kind: "detail", item });
      else notify("Appointment unavailable. Check its new date.");
      setQuery({}, { replace: true });
    }
  }, [
    identity.data,
    list.data,
    patient,
    id,
    mobile,
    query,
    requested,
    setQuery,
  ]);
  const items = (list.data?.appointments || []).filter(
    (a) => !filter || a.status === filter,
  );
  const daily = items.filter((a) => a.date === day);
  const chooseDate = (d: string) => {
    if (d >= "2000-01-01" && d <= "2099-12-31") setDay(d);
  };
  function jump(delta: number) {
    chooseDate(
      view === "Month"
        ? monthStart(day, delta)
        : shift(day, delta * (view === "Week" ? 7 : 1)),
    );
  }
  const settings = schedule.data;
  const hours = settings?.days[weekday(day)];
  const closed = !!settings && (!hours?.open || settings.blocked.includes(day));
  const book = () => show({ kind: "new" });
  const swipe = useSwipe(
    () => jump(1),
    () => jump(-1),
  );
  const tools = (
    <>
      <button
        className="secondary"
        disabled={!settings}
        onClick={() => {
          showMore(false);
          edit(true);
        }}
      >
        <Settings2 />
        Availability
      </button>
      <button
        className="secondary"
        disabled={!settings}
        onClick={() => {
          showMore(false);
          showShare(true);
        }}
      >
        <Link2 />
        Booking link
      </button>
    </>
  );
  const allDay = list.data?.appointments.filter((a) => a.date === day) ?? [];
  return (
    <div className="apt">
      <div className="page-title">
        <h1>Appointments</h1>
        {mobile && (
          <button
            className="icon"
            aria-label="More appointment options"
            onClick={() => showMore(true)}
          >
            <Ellipsis />
          </button>
        )}
        <div className="actions">
          {!mobile && tools}
          <button
            className="secondary"
            onClick={() => show({ kind: "walk-in" })}
          >
            <UserPlus />
            Walk-in
          </button>
          <button className="primary" onClick={book}>
            <Plus />
            Book appointment
          </button>
        </div>
      </div>
      {more && (
        <Modal title="Appointment options" close={() => showMore(false)}>
          <div className="stack">{tools}</div>
        </Modal>
      )}
      {jumping && (
        <JumpToDay
          day={day}
          select={(value) => {
            chooseDate(value);
            setView("Day");
          }}
          close={() => askDay(false)}
        />
      )}
      {patient && <Loading state={identity} />}
      {schedule.error && <Loading state={schedule} />}
      <section
        className="card padded stack apt-calendar"
        {...(mobile ? swipe : {})}
      >
        <div className="between wrap apt-tools">
          <div className="actions">
            <button className="secondary" onClick={() => chooseDate(today())}>
              Today
            </button>
            <button
              className="icon"
              aria-label={"Previous " + view.toLowerCase()}
              onClick={() => jump(-1)}
            >
              <ChevronLeft />
            </button>
            <button
              className="icon"
              aria-label={"Next " + view.toLowerCase()}
              onClick={() => jump(1)}
            >
              <ChevronRight />
            </button>
            {mobile ? (
              <button
                className="apt-date"
                aria-label="Go to date"
                onClick={() => askDay(true)}
              >
                <CalendarDays />
                {view === "Month" ? monthTitle(day) : date(day)}
              </button>
            ) : (
              <h2>
                {view === "Day"
                  ? date(day)
                  : view === "Week"
                    ? date(from) + " – " + date(to)
                    : monthTitle(day)}
              </h2>
            )}
          </div>
          <div className="actions">
            <select
              aria-label="Filter appointment status"
              value={filter}
              onChange={(e) => choose(e.target.value)}
            >
              <option value="">All statuses</option>
              {states.map((s) => (
                <option value={s} key={s}>
                  {statusLabels[s]}
                </option>
              ))}
            </select>
            <div className="switch">
              {views.map((v) => (
                <button
                  key={v}
                  aria-pressed={view === v}
                  onClick={() => setView(v)}
                >
                  {v}
                </button>
              ))}
            </div>
          </div>
        </div>
        {list.data ? (
          <>
            {mobile && view === "Day" && (
              <div className="apt-day-strip">
                {Array.from({ length: 7 }, (_, i) => shift(day, i - 3)).map(
                  (d) => (
                    <button
                      type="button"
                      key={d}
                      aria-pressed={day === d}
                      aria-label={date(d)}
                      aria-current={d === today() ? "date" : undefined}
                      disabled={d < "2000-01-01" || d > "2099-12-31"}
                      onClick={() => chooseDate(d)}
                    >
                      <small>{dayName(d).slice(0, 3)}</small>
                      <strong>{Number(d.slice(-2))}</strong>
                    </button>
                  ),
                )}
              </div>
            )}
            {view !== "Day" && (
              <Calendar
                day={day}
                view={view}
                items={items}
                settings={settings}
                select={chooseDate}
              />
            )}
            <div className="between wrap apt-agenda">
              <h2>
                <CalendarDays />
                {dayName(day)}, {date(day)} <small>({daily.length})</small>
              </h2>
              {hours && (
                <small>
                  <Clock3 />{" "}
                  {closed
                    ? "Clinic closed"
                    : (hours.doctorStart ? "Doctor · " : "") +
                      appointmentTime(hours.doctorStart || hours.start) +
                      " – " +
                      appointmentTime(hours.doctorEnd || hours.end) +
                      " IST"}
                </small>
              )}
            </div>
            {mobile && allDay.length > 0 && (
              <div className="apt-totals">
                <small>
                  {allDay.filter((a) => a.status === "waiting").length} waiting
                </small>
                <small>
                  {allDay.filter((a) => a.status === "in_consultation").length}{" "}
                  in consultation
                </small>
                <small>
                  {allDay.filter((a) => a.status === "completed").length}{" "}
                  completed
                </small>
              </div>
            )}
            {daily.length ? (
              <div>
                {daily.map((a) => (
                  <Fragment key={a.id}>
                    <button
                      type="button"
                      className="apt-row"
                      onClick={() => show({ kind: "detail", item: a })}
                    >
                      <span>
                        <strong>{appointmentTime(a.time)}</strong>
                        <small>{a.duration} min</small>
                      </span>
                      <span>
                        <strong>{a.name}</strong>
                        <small>
                          {a.number ? patientID(a.number) + " · " : ""}
                          {a.phone}
                        </small>
                      </span>
                      <span>
                        <small>
                          {a.source === "walk_in"
                            ? "Walk-in"
                            : a.source === "online"
                              ? "Online booking"
                              : "Clinic booking"}
                        </small>
                        <span className="apt-reason">{a.reason}</span>
                      </span>
                      <AppointmentBadge status={a.status} />
                      <ChevronRight />
                    </button>
                    {mobile && (
                      <PhoneAgendaActions a={a} reload={list.reload} />
                    )}
                  </Fragment>
                ))}
              </div>
            ) : (
              <Empty
                icon={CalendarClock}
                title={
                  filter
                    ? "No matching appointments"
                    : "No appointments on this date"
                }
                text={
                  filter
                    ? "Try a different status or date."
                    : closed
                      ? "Check the doctor's availability or choose a different date."
                      : "Schedule a consultation or register a walk-in."
                }
              >
                {filter ? (
                  <button className="secondary" onClick={() => choose("")}>
                    Reset filter
                  </button>
                ) : closed ? (
                  <button className="secondary" onClick={() => edit(true)}>
                    View availability
                  </button>
                ) : (
                  <button className="secondary" onClick={book}>
                    <CalendarCheck />
                    Book a slot
                  </button>
                )}
              </Empty>
            )}
          </>
        ) : (
          <Loading state={list} />
        )}
      </section>
      {share && settings && (
        <Modal title="Patient self-booking" close={() => showShare(false)}>
          <div className="stack">
            {settings.enabled ? (
              <ShareLink token={settings.token} />
            ) : (
              <p>
                Patients can book available time slots online up to 90 days
                ahead. Open Availability and enable patient self-booking to
                create a link.
              </p>
            )}
            <div className="actions end">
              <button className="secondary" onClick={() => showShare(false)}>
                Close
              </button>
              <button
                className="primary"
                onClick={() => {
                  showShare(false);
                  edit(true);
                }}
              >
                Open availability
              </button>
            </div>
          </div>
        </Modal>
      )}
      {editing && settings && (
        <Availability
          settings={settings}
          close={() => edit(false)}
          saved={(next) => {
            edit(false);
            schedule.replace(next);
            list.reload();
          }}
        />
      )}
      {action && (
        <Booking
          action={action}
          start={day}
          close={() => {
            show(undefined);
            list.reload();
          }}
          onUpdate={(a) => {
            choose("");
            setDay(a.date);
            list.reload();
          }}
        />
      )}
    </div>
  );
}
