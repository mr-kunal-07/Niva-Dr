import { useEffect, useState, type FormEvent } from "react";
import { Link } from "react-router-dom";
import {
  BellRing,
  CalendarClock,
  Check,
  ChevronDown,
  ChevronRight,
  Phone,
  MessageCircle,
  MessageSquare,
  Plus,
  Search,
} from "lucide-react";
import {
  api,
  date,
  istTime,
  notify,
  patientID,
  today,
  useAPI,
  useSave,
  type Channel,
  type ClinicProfile,
  type Directory,
  type Patient,
  type Queue,
  type Reminder,
} from "./api";
import { Empty, ErrorBox, Identity, Loading, Modal, Pager } from "./ui";
import { useMobile, useSwipe } from "./mobile";
import "./mobile-follow.css";
import { DateField } from "./DateField";
const labels = { sms: "SMS", whatsapp: "WhatsApp" };
const options = [
  "scheduled",
  "accepted",
  "delivered",
  "failed",
  "cancelled",
  "unknown",
  "sending",
];
type Action = {
  initialDate?: string;
  kind: "new" | "retry" | "cancel" | "reschedule";
  item?: Reminder;
};
const actions = {
  new: "Schedule reminder",
  retry: "Retry reminder",
  reschedule: "Reschedule",
  cancel: "Cancel reminder",
};
function ReminderDialog({
  action,
  patient,
  channels,
  close,
  done,
}: {
  action: Action;
  patient?: Patient;
  channels: Queue["channels"];
  close: () => void;
  done: () => void;
}) {
  const { kind, item } = action;
  const [p, select] = useState(patient);
  const [search, setSearch] = useState("");
  const [query, setQuery] = useState("");
  useEffect(() => {
    const id = setTimeout(() => setQuery(search), 300);
    return () => clearTimeout(id);
  }, [search]);
  const directory = useAPI<Directory>(
    !p && !item ? "patients?limit=5&q=" + encodeURIComponent(query) : null,
  );
  const [chosen, setChannel] = useState<Channel>();
  const channel =
    item?.channel || chosen || (p?.whatsappConsent ? "whatsapp" : "sms");
  const { busy, error, save } = useSave();
  const [when, setWhen] = useState(
    item?.followUp || action.initialDate || today(2),
  );
  const initialDue =
    item && kind === "reschedule"
      ? istTime(item.dueAt)
      : action.initialDate
        ? when > today(1)
          ? new Date(Date.parse(when) - 86400000).toISOString().slice(0, 10) +
            "T10:00"
          : when === today(1)
            ? when + "T09:00"
            : istTime(new Date(Date.now() + 300000))
        : today(1) + "T10:00";
  const [sendDate, setSendDate] = useState(initialDue.slice(0, 10));
  const [sendTime, setSendTime] = useState(initialDue.slice(11));
  function submit(e: FormEvent) {
    e.preventDefault();
    save(async () => {
      const times = {
        followUp: when,
        dueAt: sendDate + "T" + sendTime + ":00+05:30",
      };
      if (item)
        await api(
          "reminders/" + item.id,
          kind === "cancel" ? { action: kind } : { action: kind, ...times },
          "PATCH",
        );
      else await api("reminders", { ...times, patientId: p?.id, channel });
      done();
      notify(kind === "cancel" ? "Reminder cancelled" : "Reminder scheduled");
    });
  }
  const consent = !!item || p?.whatsappConsent || p?.smsConsent;
  return (
    <Modal title={actions[kind]} close={close}>
      {!item && !p ? (
        <div className="stack">
          <div className="search">
            <Search />
            <input
              aria-label="Find patient"
              type="search"
              placeholder="Search name, mobile or patient ID"
              value={search}
              onChange={(e) => setSearch(e.target.value)}
              maxLength={120}
            />
          </div>
          {directory.data ? (
            directory.data.total ? (
              <div>
                {directory.data.patients.map((m) => (
                  <button
                    className="line-item"
                    key={m.id}
                    onClick={() => select(m)}
                  >
                    <div>
                      <strong>{m.name}</strong>
                      <small>
                        {patientID(m.number)} · {m.phone}
                      </small>
                    </div>
                    <ChevronRight />
                  </button>
                ))}
              </div>
            ) : (
              <p>
                No patients found.{" "}
                <Link className="link" to="/patients/new">
                  Add patient
                </Link>
              </p>
            )
          ) : (
            <Loading state={directory} />
          )}
        </div>
      ) : (
        <form onSubmit={submit} className="stack">
          <div className="between">
            <div>
              <strong>{p?.name || item?.patientName}</strong>
              <small>{patientID((p?.number || item?.number)!)}</small>
            </div>
            {p && !patient && (
              <button
                type="button"
                className="link"
                onClick={() => {
                  select(undefined);
                  setChannel(undefined);
                }}
              >
                Change
              </button>
            )}
          </div>
          {kind === "cancel" ? (
            <p>
              Cancel this {labels[channel]} reminder for the follow-up on{" "}
              {date(item!.followUp)}?
            </p>
          ) : !consent ? (
            <p>
              Consent is required before sending reminders.{" "}
              <Link
                className="link"
                to={
                  "/patients/" +
                  p?.id +
                  "?consent=1" +
                  (action.initialDate ? "&returnToReminder=1" : "")
                }
                onClick={close}
              >
                Manage consent
              </Link>
            </p>
          ) : (
            <>
              <div>
                <strong>Channel</strong>
                <div className="choices">
                  {(["whatsapp", "sms"] as const).map((key) => {
                    const enabled = item
                      ? item.channel === key
                      : key === "sms"
                        ? p?.smsConsent
                        : p?.whatsappConsent;
                    return (
                      <button
                        type="button"
                        key={key}
                        className="secondary"
                        aria-pressed={key === channel}
                        disabled={!enabled}
                        onClick={() => setChannel(key)}
                      >
                        {key === "sms" ? <MessageSquare /> : <MessageCircle />}
                        {labels[key]}
                        {channel === key && <Check />}
                      </button>
                    );
                  })}
                </div>
                {!item && (!p?.smsConsent || !p?.whatsappConsent) && (
                  <small>Only consented channels are available.</small>
                )}
              </div>
              <DateField
                label="Follow-up date"
                min={today()}
                defaultValue={when}
                onChange={setWhen}
              />
              <div className="grid-form send-fields">
                <DateField
                  label="Send date (IST)"
                  min={today()}
                  max={when}
                  defaultValue={sendDate}
                  onChange={setSendDate}
                />
                <label>
                  Send time (IST)
                  <input
                    type="time"
                    required
                    min={sendDate === today() ? istTime().slice(11) : undefined}
                    value={sendTime}
                    onChange={(e) => setSendTime(e.target.value)}
                  />
                </label>
              </div>
              {!channels[channel] && (
                <div className="notice">
                  {labels[channel]} delivery is off. This reminder will stay
                  queued until the channel is enabled. Past follow-up dates will
                  be skipped.
                </div>
              )}
            </>
          )}
          <ErrorBox error={error} />
          <div className="actions end">
            <button className="secondary" type="button" onClick={close}>
              {kind === "cancel" ? "Keep reminder" : "Close"}
            </button>
            {consent && (
              <button className="primary" disabled={busy}>
                {actions[kind]}
              </button>
            )}
          </div>
        </form>
      )}
    </Modal>
  );
}
type ReturnVisit = Pick<
  Patient,
  "id" | "name" | "number" | "phone" | "whatsappConsent"
> & { followUp: string };

function chatURL(p: ReturnVisit, clinic?: ClinicProfile) {
  const contact = clinic?.whatsappNumber;
  const url = "https://wa.me/" + p.phone.replace(/\D/g, "");
  if (!p.whatsappConsent) return url;
  const message = [
    "Hello, this is " + (clinic?.clinicName || "your clinic") + ".",
    p.followUp < today()
      ? "Your follow-up was due on " +
        date(p.followUp) +
        ". Please contact us to reschedule."
      : "This is a reminder for your follow-up on " +
        date(p.followUp) +
        ". Please confirm your availability.",
    contact ? "Clinic WhatsApp: " + contact : "",
  ]
    .filter(Boolean)
    .join(" ");
  return url + "?text=" + encodeURIComponent(message);
}

type ReturnPage = { items: ReturnVisit[]; total: number };

// Follow-up search and tab counts must include all pages. Fetch in bounded
// batches so a large directory cannot exhaust the clinic's connection pool.
async function allReturns(signal: AbortSignal) {
  const load = (page: number) =>
    api<ReturnPage>("follow-ups?page=" + page, undefined, "GET", signal);
  const first = await load(1);
  const items = [...first.items];
  const pages = Math.ceil(first.total / 10);
  for (let i = 2; i <= pages; i += 3) {
    const next = await Promise.all(
      Array.from({ length: Math.min(3, pages - i + 1) }, (_, j) => load(i + j)),
    );
    for (const result of next) {
      if (result.total !== first.total)
        throw Error(
          "Follow-ups changed while loading. Refresh to see the latest list.",
        );
      items.push(...result.items);
    }
  }
  if (new Set(items.map((p) => p.id + p.followUp)).size !== first.total)
    throw Error(
      "Follow-ups changed while loading. Refresh to see the latest list.",
    );
  return items;
}
const bands = ["Overdue", "Today", "Upcoming"];
function MobileReturns({
  clinic,
  revision,
}: {
  clinic?: ClinicProfile;
  revision: number;
}) {
  const [rows, setRows] = useState<ReturnVisit[]>();
  const [failure, fail] = useState("");
  const [tick, bump] = useState(0);
  const [query, setQuery] = useState("");
  const [filter, choose] = useState<number>();
  const [limit, show] = useState(10);
  const reload = () => bump((n) => n + 1);
  useEffect(() => {
    const controller = new AbortController();
    fail("");
    allReturns(controller.signal)
      .then((data) => {
        if (!controller.signal.aborted) setRows(data);
      })
      .catch((error) => {
        if (!controller.signal.aborted) fail(error.message);
      });
    return () => controller.abort();
  }, [tick, revision]);
  useEffect(() => {
    function resume() {
      if (!document.hidden) reload();
    }
    document.addEventListener("visibilitychange", resume);
    const t = setInterval(resume, 60000);
    return () => {
      document.removeEventListener("visibilitychange", resume);
      clearInterval(t);
    };
  }, []);
  const term = query.trim().toLowerCase();
  const phone = term.replace(/[+()\s-]/g, "");
  const groups: ReturnVisit[][] = [[], [], []];
  const day = today();
  for (const p of rows || []) {
    if (
      term &&
      !p.name.toLowerCase().includes(term) &&
      !(phone && p.phone.includes(phone)) &&
      !patientID(p.number).toLowerCase().includes(term)
    )
      continue;
    groups[p.followUp < day ? 0 : p.followUp > day ? 2 : 1].push(p);
  }
  const selected = filter ?? [1, 0, 2].find((i) => groups[i].length) ?? 1;
  function pick(index: number) {
    choose(index);
    show(10);
  }
  const swipe = useSwipe(
    () => pick(Math.min(2, selected + 1)),
    () => pick(Math.max(0, selected - 1)),
  );
  const visible = groups[selected];
  return (
    <section className="mobile-returns" {...swipe}>
      <div className="search">
        <Search />
        <input
          aria-label="Search follow-ups"
          type="search"
          maxLength={120}
          placeholder="Name, mobile or ID"
          value={query}
          onChange={(e) => {
            setQuery(e.target.value);
            choose(undefined);
            show(10);
          }}
        />
      </div>
      {failure || !rows ? (
        <Loading state={{ reload, error: failure }} />
      ) : (
        <>
          <div
            className="mobile-return-filters"
            role="group"
            aria-label="Follow-up dates"
          >
            {bands.map((label, i) => (
              <button
                key={label}
                type="button"
                aria-pressed={selected === i}
                onClick={() => pick(i)}
              >
                {label}
                <strong>{groups[i].length}</strong>
              </button>
            ))}
          </div>
          {!visible.length ? (
            <div className="card padded">
              <Empty
                icon={CalendarClock}
                title={
                  term
                    ? "No matching follow-ups"
                    : selected === 1
                      ? "No follow-ups today"
                      : "No " + bands[selected].toLowerCase() + " follow-ups"
                }
                text={
                  term
                    ? "Try another name, number or patient ID."
                    : !rows.length
                      ? "Set a return date when recording a visit."
                      : "Select another date group to see return visits."
                }
              >
                {term ? (
                  <button
                    className="secondary"
                    onClick={() => {
                      setQuery("");
                      choose(undefined);
                      show(10);
                    }}
                  >
                    Clear search
                  </button>
                ) : !rows.length ? (
                  <Link className="secondary" to="/patients">
                    Find a patient
                  </Link>
                ) : null}
              </Empty>
            </div>
          ) : (
            <>
              {visible.slice(0, limit).map((p) => (
                <article
                  key={p.id + p.followUp}
                  className="card padded return-visit"
                >
                  <Identity {...p} />
                  <div className="return-date">
                    <strong>{date(p.followUp)}</strong>
                    <small className={selected === 0 ? "danger" : ""}>
                      {selected === 0
                        ? Math.round(
                            (Date.parse(day) - Date.parse(p.followUp)) /
                              86400000,
                          ) + "d overdue"
                        : bands[selected]}
                    </small>
                  </div>
                  <div className="mobile-return-contact">
                    <span>{p.phone}</span>
                    {!p.whatsappConsent && (
                      <Link
                        className="link"
                        to={"/patients/" + p.id + "?consent=1"}
                      >
                        Manage consent
                      </Link>
                    )}
                  </div>
                  <a
                    className="secondary"
                    aria-label={"Call " + p.name}
                    href={"tel:" + p.phone}
                  >
                    <Phone /> Call
                  </a>
                  <a
                    className="secondary"
                    target="_blank"
                    rel="noopener noreferrer"
                    href={chatURL(p, clinic)}
                    aria-label={"Open WhatsApp chat with " + p.name}
                  >
                    <MessageCircle /> WhatsApp
                  </a>
                </article>
              ))}
              {visible.length > limit && (
                <button
                  className="secondary"
                  onClick={() => show((n) => n + 10)}
                >
                  Show more ({visible.length - limit})
                </button>
              )}
            </>
          )}
        </>
      )}
      <div className="mobile-return-help">
        <Link className="link" to="/profile">
          <MessageCircle />
          {clinic?.whatsappNumber || "Set clinic WhatsApp number"}
        </Link>
        <small>
          Chats open in your signed-in WhatsApp account. Review drafts before
          sending.
        </small>
      </div>
    </section>
  );
}
function ReturnVisits({ clinic }: { clinic?: ClinicProfile }) {
  const [page, setPage] = useState(1);
  const state = useAPI<{ items: ReturnVisit[]; total: number }>(
    "follow-ups?page=" + page,
  );
  const contact = clinic?.whatsappNumber;
  return (
    <section className="card padded stack return-visits">
      <div className="between wrap">
        <h2>
          <CalendarClock />
          Patient follow-ups
        </h2>
        <Link className="link" to="/profile">
          <MessageCircle />
          {contact || "Set clinic WhatsApp number"}
        </Link>
      </div>
      {state.data ? (
        state.data.items.length ? (
          <>
            <div>
              {state.data.items.map((p) => (
                <article key={p.id + p.followUp} className="return-visit">
                  <Identity {...p} />
                  <div>
                    <strong>{date(p.followUp)}</strong>
                    <small className={p.followUp < today() ? "danger" : ""}>
                      {p.followUp < today()
                        ? "Overdue"
                        : p.followUp === today()
                          ? "Today"
                          : "Upcoming"}
                    </small>
                  </div>
                  <div>
                    <span>{p.phone}</span>
                    {!p.whatsappConsent && (
                      <Link
                        className="link"
                        to={"/patients/" + p.id + "?consent=1"}
                      >
                        Manage consent
                      </Link>
                    )}
                  </div>
                  <a
                    className="secondary"
                    target="_blank"
                    rel="noopener noreferrer"
                    href={chatURL(p, clinic)}
                    aria-label={"Open WhatsApp chat with " + p.name}
                  >
                    <MessageCircle />
                    WhatsApp
                  </a>
                </article>
              ))}
            </div>
            <small>
              Opens your signed-in WhatsApp account. Only patients who approved
              WhatsApp get a prefilled draft. Review it before sending.
            </small>
            <Pager
              page={page}
              total={state.data.total}
              limit={10}
              set={setPage}
            />
          </>
        ) : (
          <Empty
            icon={CalendarClock}
            title="No follow-ups due"
            text="Set a return date when recording a visit."
          >
            <Link className="secondary" to="/patients">
              Find a patient
            </Link>
          </Empty>
        )
      ) : (
        <Loading state={state} />
      )}
    </section>
  );
}
export function FollowUps({
  patient,
  clinic,
  suggestedDate,
}: {
  patient?: Patient;
  clinic?: ClinicProfile;
  suggestedDate?: string;
}) {
  const mobile = useMobile() && !patient;
  const [history, expand] = useState(false);
  const [status, filter] = useState("");
  const [page, setPage] = useState(1);
  const [action, show] = useState<Action | undefined>(
    suggestedDate ? { kind: "new", initialDate: suggestedDate } : undefined,
  );
  const [revision, refresh] = useState(0);
  const limit = patient ? 5 : 12;
  const state = useAPI<Queue>(
    "reminders?patientId=" +
      (patient?.id || "") +
      "&status=" +
      status +
      "&page=" +
      page +
      "&limit=" +
      limit,
  );
  const { data } = state;
  useEffect(() => {
    const t = setInterval(state.reload, 45000);
    return () => clearInterval(t);
  }, []);
  const add = (
    <button
      className={patient ? "link" : "primary"}
      disabled={!data}
      onClick={() => show({ kind: "new" })}
    >
      <Plus />
      Schedule reminder
    </button>
  );
  const warning =
    data && (!data.channels.sms || !data.channels.whatsapp)
      ? !data.channels.sms && !data.channels.whatsapp
        ? "WhatsApp and SMS"
        : data.channels.sms
          ? "WhatsApp"
          : "SMS"
      : "";
  return (
    <>
      {!patient && (
        <div className="page-title">
          <h1>Follow-ups</h1>
          {add}
        </div>
      )}
      {mobile ? (
        <MobileReturns clinic={clinic} revision={revision} />
      ) : (
        !patient && <ReturnVisits key={revision} clinic={clinic} />
      )}
      <section className="card padded stack">
        {mobile && (
          <>
            {warning && (
              <details className="notice mobile-delivery">
                <summary>
                  {warning} delivery is off
                  <ChevronDown />
                </summary>
                <small>
                  Reminders for disabled channels stay queued until delivery is
                  enabled. Past follow-up dates will be skipped.
                </small>
              </details>
            )}
            <button
              type="button"
              className="mobile-history-toggle"
              aria-expanded={history}
              onClick={() => expand(!history)}
            >
              <CalendarClock />
              Reminder history
              <ChevronDown />
            </button>
          </>
        )}
        {(!mobile || history) && (
          <div className="between wrap">
            {!mobile && (
              <h2>
                <CalendarClock />
                {patient ? "Reminders" : "Reminder history"}
              </h2>
            )}
            {patient ? (
              patient.archived ? null : (
                add
              )
            ) : (
              <select
                className="status-select"
                aria-label="Filter status"
                value={status}
                onChange={(e) => {
                  filter(e.target.value);
                  setPage(1);
                }}
              >
                <option value="">All statuses</option>
                {options.map((o) => (
                  <option key={o} value={o}>
                    {o[0].toUpperCase() + o.slice(1)}
                  </option>
                ))}
              </select>
            )}
          </div>
        )}
        {data ? (
          <>
            {!mobile &&
              !patient &&
              (!data.channels.sms || !data.channels.whatsapp) && (
                <div className="notice">
                  {!data.channels.sms && !data.channels.whatsapp
                    ? "WhatsApp and SMS"
                    : data.channels.sms
                      ? "WhatsApp"
                      : "SMS"}{" "}
                  automatic delivery is off. Reminders for disabled channels
                  stay queued until delivery is enabled.
                </div>
              )}
            {(!mobile || history) &&
              (data.reminders.length ? (
                <div>
                  {data.reminders.map((r) => (
                    <article key={r.id} className="reminder">
                      {!patient && (
                        <Identity
                          name={r.patientName}
                          number={r.number}
                          id={r.patientId}
                        />
                      )}
                      <div className="reminder-info">
                        <strong>
                          {labels[r.channel]} · {date(r.dueAt, true)} IST
                        </strong>
                        <small>Follow-up on {date(r.followUp)}</small>
                      </div>
                      <div className="status-actions">
                        <span className={"pill " + r.status}>{r.status}</span>
                        {["scheduled", "failed"].includes(r.status) && (
                          <>
                            <button
                              className="link"
                              onClick={() =>
                                show({
                                  kind:
                                    r.status === "failed"
                                      ? "retry"
                                      : "reschedule",
                                  item: r,
                                })
                              }
                            >
                              {r.status === "failed" ? "Retry" : "Reschedule"}
                            </button>
                            <button
                              className="link danger"
                              onClick={() => show({ kind: "cancel", item: r })}
                            >
                              Cancel
                            </button>
                          </>
                        )}
                      </div>
                      {r.lastError && (
                        <small className="span">{r.lastError}</small>
                      )}
                    </article>
                  ))}
                  <Pager
                    page={page}
                    total={data.total}
                    limit={limit}
                    set={setPage}
                  />
                </div>
              ) : (
                <Empty
                  icon={BellRing}
                  title="No reminders here"
                  text={
                    status
                      ? "Try a different status."
                      : patient?.archived
                        ? "This profile is archived."
                        : "Schedule a reminder for the next follow-up date."
                  }
                >
                  {status ? (
                    <button
                      className="secondary"
                      onClick={() => {
                        filter("");
                        setPage(1);
                      }}
                    >
                      Clear filter
                    </button>
                  ) : (
                    !patient?.archived && (
                      <button
                        className="secondary"
                        onClick={() => show({ kind: "new" })}
                      >
                        Create reminder
                      </button>
                    )
                  )}
                </Empty>
              ))}
            {action && (
              <ReminderDialog
                action={action}
                patient={patient}
                channels={data.channels}
                close={() => show(undefined)}
                done={() => {
                  show(undefined);
                  refresh((n) => n + 1);
                  if (mobile) expand(true);
                  filter("");
                  setPage(1);
                  state.reload();
                }}
              />
            )}
          </>
        ) : (
          <Loading state={state} />
        )}
      </section>
    </>
  );
}
