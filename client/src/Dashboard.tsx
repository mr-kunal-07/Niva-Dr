import { useEffect, useState } from "react";
import { Link } from "react-router-dom";
import {
  BellRing,
  ChartNoAxesCombined,
  ChevronDown,
  MessageCircle,
  Phone,
  UserRoundPlus,
  CalendarCheck2,
  ChevronRight,
  Plus,
  IndianRupee,
  Search,
  Stethoscope,
  UsersRound,
} from "lucide-react";
import {
  date,
  today,
  istTime,
  useAPI,
  type Summary,
  type Queue,
  type Point,
  type Directory,
} from "./api";
import { Identity, Loading, Empty, Modal } from "./ui";
import { DateField } from "./DateField";
import { useMobile } from "./mobile";
import "./mobile-dashboard.css";
import {
  type Appointment,
  appointmentTime,
  AppointmentBadge,
} from "./Appointments";
const money = (n: number) =>
  "₹" + n.toLocaleString("en-IN", { maximumFractionDigits: 2 });
function comparison(value: number, last: number) {
  if (!last) return value ? "New this period" : "No change";
  const delta = ((value - last) / last) * 100;
  return delta
    ? (delta > 0 ? "↑ " : "↓ ") +
        Math.abs(delta).toLocaleString("en-IN", { maximumFractionDigits: 1 }) +
        "% vs prior"
    : "No change";
}
function periodBins(points: Point[]) {
  const step = Math.ceil(points.length / 31);
  if (step === 1) return points;
  const bins = [];
  for (let i = 0; i < points.length; i += step) {
    const range = points.slice(i, i + step);
    bins.push(
      range.reduce(
        (sum, p) => ({
          ...sum,
          visits: sum.visits + p.visits,
          patients: sum.patients + p.patients,
          paid: sum.paid + p.paid,
        }),
        {
          label: range[0].label + " – " + range[range.length - 1].label,
          visits: 0,
          patients: 0,
          paid: 0,
        },
      ),
    );
  }
  return bins;
}
function Trend({ points: daily }: { points: Point[] }) {
  const points = periodBins(daily);
  const max = Math.max(4, ...points.map((d) => Math.max(d.visits, d.patients)));
  const step = Math.ceil(max / 4);
  return (
    <div
      className="chart"
      aria-label="Visits and new registrations by day"
      role="figure"
    >
      {[4, 3, 2, 1, 0].map((i) => (
        <div className="rule" key={i} style={{ top: (4 - i) * 25 + "%" }}>
          <small>{step * i}</small>
        </div>
      ))}
      <div
        className={
          points.length > 7 || points[0].label.includes("/")
            ? "bars month"
            : "bars"
        }
      >
        {points.map((p, i) => (
          <div
            className="day"
            key={i}
            tabIndex={0}
            aria-label={
              p.label +
              ", " +
              p.visits +
              " visits, " +
              p.patients +
              " registrations"
            }
          >
            <span style={{ height: (p.visits * 25) / step + "%" }} />
            <span style={{ height: (p.patients * 25) / step + "%" }} />
            {(!p.label.includes("/") ||
              i === 0 ||
              i === points.length - 1 ||
              (points.length > 5 && i === Math.floor(points.length / 2))) && (
              <small>
                {i === points.length - 1
                  ? p.label.slice(-10)
                  : p.label.slice(0, 10)}
              </small>
            )}
            <div className="tooltip">
              {p.label}
              <br />
              {p.visits} visits
              <br />
              {p.patients} new
            </div>
          </div>
        ))}
      </div>
    </div>
  );
}

function Revenue({ daily }: { daily: Point[] }) {
  const bins = periodBins(daily);
  const max = Math.max(...bins.map((d) => d.paid), 1);
  const [hover, setHover] = useState<number>();
  const i = hover !== undefined && bins[hover] ? hover : bins.length - 1;
  const x = (idx: number) => ((idx + 0.5) * 500) / bins.length;
  const y = (idx: number) => 132 - (bins[idx].paid / max) * 114;
  const line = bins.map((_, i) => x(i) + "," + y(i)).join(" ");
  return (
    <div
      className="revenue-chart"
      role="figure"
      aria-label="Payments by visit date"
    >
      <div className="between">
        <small>{bins[i].label}</small>
        <strong>{money(bins[i].paid)}</strong>
      </div>
      <div className="revenue-line" onMouseLeave={() => setHover(undefined)}>
        <svg
          viewBox="0 0 500 136"
          preserveAspectRatio="none"
          aria-hidden="true"
        >
          <defs>
            <linearGradient id="wash" x2="0" y2="1">
              <stop stopColor="#4c87ed" stopOpacity=".24" />
              <stop offset="1" stopColor="#4c87ed" stopOpacity=".02" />
            </linearGradient>
          </defs>
          {[18, 56, 94, 132].map((v) => (
            <path
              key={v}
              d={"M0 " + v + "H500"}
              stroke="#d9e7e4"
              strokeDasharray="3 3"
            />
          ))}
          <polygon
            points={x(0) + ",132 " + line + " " + x(bins.length - 1) + ",132"}
            fill="url(#wash)"
          />
          <polyline
            points={line}
            stroke="#3574ce"
            strokeWidth="2.6"
            fill="none"
            vectorEffect="non-scaling-stroke"
          />
          <circle cx={x(i)} cy={y(i)} r="4" fill="#3574ce" />
        </svg>
        {bins.map((p, j) => (
          <button
            key={j}
            aria-label={p.label + " " + money(p.paid)}
            onFocus={() => setHover(j)}
            onMouseEnter={() => setHover(j)}
            onClick={() => setHover(j)}
          />
        ))}
      </div>
      <div className="between">
        <small>{daily[0].label}</small>
        {daily.length > 1 && <small>{daily[daily.length - 1].label}</small>}
      </div>
    </div>
  );
}
function PatientSearch() {
  const [q, setQ] = useState("");
  const [term, setTerm] = useState("");
  const [open, setOpen] = useState(false);
  useEffect(() => {
    const t = setTimeout(() => setTerm(q.trim()), 220);
    return () => clearTimeout(t);
  }, [q]);
  const results = useAPI<Directory>(
    open && term && q.trim() === term
      ? "patients?limit=5&q=" + encodeURIComponent(term)
      : null,
  );
  return (
    <div
      className="search dash-search"
      onBlur={(e) => {
        if (!e.currentTarget.contains(e.relatedTarget)) setOpen(false);
      }}
      onKeyDown={(e) => {
        if (e.key === "Escape") setOpen(false);
      }}
    >
      <Search />
      <input
        type="search"
        aria-label="Search patients"
        placeholder="Search name, mobile or ID"
        maxLength={120}
        value={q}
        onFocus={() => setOpen(true)}
        onChange={(e) => {
          setQ(e.target.value);
          setOpen(true);
        }}
      />
      {open && q.trim() && (
        <div className="card padded matches">
          {results.data ? (
            results.data.total ? (
              results.data.patients.map((p) => <Identity key={p.id} {...p} />)
            ) : (
              <Link className="link" to="/patients/new">
                No matches · Add patient
              </Link>
            )
          ) : (
            <Loading state={results} />
          )}
        </div>
      )}
    </div>
  );
}
type Detail =
  "Patients seen" | "Visits" | "Revenue" | "Follow-ups" | "Daily breakdown";
function MetricDetail({
  s,
  label,
  first,
  last,
  close,
}: {
  s: Summary;
  label: Detail;
  first: string;
  last: string;
  close: () => void;
}) {
  const metrics = {
    "Patients seen": {
      value: s.uniquePatients,
      prior: s.previousPatients,
      description: "Each patient is counted once, even with multiple visits.",
    },
    Visits: {
      value: s.visits,
      prior: s.previousVisits,
      description: "All recorded visits, including repeat visits.",
    },
    Revenue: {
      value: money(s.paid),
      prior: money(s.previousPaid),
      description:
        "Payments are grouped by visit date. Unpaid balances and unrecorded payments are excluded.",
    },
  };
  const metric =
    label === "Follow-ups" || label === "Daily breakdown"
      ? null
      : metrics[label];
  const duration = s.trend.length;
  return (
    <Modal title={label} close={close}>
      <div className="stack metric-details">
        <small>
          {first === last ? date(last) : date(first) + " – " + date(last)} · IST
        </small>
        {metric ? (
          <>
            <div className="between">
              <div>
                <small>Selected period</small>
                <div className="value">{metric.value}</div>
              </div>
              <div>
                <small>
                  Previous {duration === 1 ? "day" : duration + " days"}
                </small>
                <div className="value">{metric.prior}</div>
              </div>
            </div>
            <p>{metric.description}</p>
          </>
        ) : null}
        {label === "Patients seen" && (
          <>
            <div className="between">
              New registrations <strong>{s.newPatients}</strong>
            </div>
            <div className="between">
              Total active profiles <strong>{s.patients}</strong>
            </div>
            <Link className="secondary" to="/patients">
              Open directory
            </Link>
          </>
        )}
        {label === "Follow-ups" && (
          <>
            <div className="between">
              Due in selected period <strong>{s.followUps}</strong>
            </div>
            <div className="between">
              Due today <strong>{s.dueToday.length}</strong>
            </div>
            <div className="between">
              Overdue <strong>{s.overdue}</strong>
            </div>
            <Link className="secondary" to="/follow-ups">
              Review follow-ups
            </Link>
          </>
        )}
        {label !== "Patients seen" && label !== "Follow-ups" && (
          <div className="daily-results">
            <div>
              <strong>Date</strong>
              <strong>New</strong>
              <strong>Visits</strong>
              <strong>Paid</strong>
            </div>
            {[...s.trend].reverse().map((d, i) => (
              <div key={i}>
                <span>
                  {date(
                    new Date(Date.parse(last) - i * 86400000)
                      .toISOString()
                      .slice(0, 10),
                  )}
                </span>
                <span>{d.patients}</span>
                <span>{d.visits}</span>
                <strong>{money(d.paid)}</strong>
              </div>
            ))}
          </div>
        )}
      </div>
    </Modal>
  );
}
export function Dashboard() {
  const mobile = useMobile();
  const [detail, inspect] = useState<Detail>();
  const [expanded, expand] = useState(false);
  useEffect(() => {
    if (!mobile) inspect(undefined);
  }, [mobile]);
  const [period, set] = useState("week");
  const [from, setFrom] = useState(today(-6)),
    [to, setTo] = useState(today());
  const [clock, tick] = useState(0);
  const [alerts, show] = useState(false);
  const day = today();
  const hour = Number(istTime().slice(11, 13));
  const stats = useAPI<Summary>(
    period === "custom" && (!from || !to)
      ? null
      : "dashboard?period=" +
          period +
          (period === "custom" ? "&from=" + from + "&to=" + to : ""),
    clock,
  );
  const upcoming = useAPI<Queue>("reminders?status=scheduled&limit=4", clock);
  const queue = useAPI<{ appointments: Appointment[] }>(
    "appointments?from=" + day + "&to=" + day,
    clock,
  );
  const active =
    queue.data?.appointments.filter(
      (a) => !["completed", "cancelled", "no_show"].includes(a.status),
    ) ?? [];
  useEffect(() => {
    const t = setInterval(() => tick((n) => n + 1), 60000);
    return () => clearInterval(t);
  }, []);
  const s = stats.data;
  const count = (s?.overdue ?? 0) + (s?.dueToday.length ?? 0) + active.length;
  const cards = s
    ? ([
        [
          "Patients seen",
          s.uniquePatients,
          UsersRound,
          comparison(s.uniquePatients, s.previousPatients),
        ],
        [
          "Visits",
          s.visits,
          Stethoscope,
          comparison(s.visits, s.previousVisits),
        ],
        [
          "Revenue",
          money(s.paid),
          IndianRupee,
          comparison(s.paid, s.previousPaid),
        ],
        [
          "Follow-ups",
          s.followUps,
          CalendarCheck2,
          s.overdue + " overdue today",
        ],
      ] as const)
    : [];
  const first =
    period === "custom"
      ? from
      : today(
          period === "yesterday"
            ? -1
            : period === "week"
              ? -6
              : period === "month"
                ? -29
                : 0,
        );
  const last =
    period === "custom" ? to : today(period === "yesterday" ? -1 : 0);
  const charts = s ? (
    <>
      <section className="card padded activity">
        <div className="between wrap">
          <h2>Patient activity</h2>
          <div className="legend">
            <span>Visits</span>
            <span>New patients</span>
          </div>
        </div>
        {s.visits + s.newPatients ? (
          <Trend points={s.trend} />
        ) : (
          <Empty
            icon={Stethoscope}
            title="No activity in this period"
            text="Registrations and visits will appear here."
          >
            <Link className="secondary" to="/patients/new">
              <Plus />
              Add patient
            </Link>
          </Empty>
        )}
      </section>
      <section className="card padded activity">
        <div className="between wrap">
          <h2>Revenue</h2>
          <small>Paid amount by visit date</small>
        </div>
        {s.paid ? (
          <Revenue key={period + from + to} daily={s.trend} />
        ) : (
          <Empty
            icon={IndianRupee}
            title="No payments recorded"
            text="Enter the amount paid when saving a visit."
          >
            <Link className="link" to="/patients">
              Find a patient <ChevronRight />
            </Link>
          </Empty>
        )}
      </section>
    </>
  ) : null;
  const todayRows = s ? (
    <>
      <section className="card padded">
        <div className="between">
          <h2>
            Today’s patient queue
            {mobile && active.length > 0 && (
              <span className="pill">{active.length}</span>
            )}
          </h2>
          <Link className="link" to="/appointments">
            {mobile ? "View all" : "Calendar"} <ChevronRight />
          </Link>
        </div>
        {!queue.data ? (
          <Loading state={queue} />
        ) : active.length ? (
          <div className="daily-list">
            {(mobile ? active.slice(0, 3) : active).map((a) => (
              <Link
                className="line-item"
                key={a.id}
                to={"/appointments?date=" + day + "&appointment=" + a.id}
              >
                <small>{mobile ? appointmentTime(a.time) : a.time}</small>
                <strong>{a.name}</strong>
                <AppointmentBadge status={a.status} />
              </Link>
            ))}
          </div>
        ) : mobile ? (
          <Link className="line-item quiet-day" to="/appointments">
            <CalendarCheck2 />
            Queue is clear<span>Open calendar</span>
          </Link>
        ) : (
          <Empty
            icon={CalendarCheck2}
            title="Queue is clear"
            text="Book a time or check in a walk-in patient."
          >
            <Link className="secondary" to="/appointments">
              Open calendar
            </Link>
          </Empty>
        )}
      </section>
      <section className="card padded">
        <div className="between">
          <h2>
            Today’s follow-ups
            {mobile && s.dueToday.length > 0 && (
              <span className="pill">{s.dueToday.length}</span>
            )}
          </h2>
          <Link className="link" to="/follow-ups">
            View all <ChevronRight />
          </Link>
        </div>
        {s.dueToday.length ? (
          <div className="daily-list">
            {(mobile ? s.dueToday.slice(0, 3) : s.dueToday).map((p) => (
              <div className="line-item" key={p.id}>
                <Identity {...p} />
                <a
                  className="link"
                  aria-label={mobile ? "Call " + p.name : undefined}
                  href={"tel:" + p.phone}
                >
                  {mobile ? <Phone /> : "Call"}
                </a>
                <a
                  className="link"
                  aria-label={mobile ? "WhatsApp " + p.name : undefined}
                  target="_blank"
                  rel="noreferrer"
                  href={"https://wa.me/" + p.phone.replace(/\D/g, "")}
                >
                  {mobile ? <MessageCircle /> : "WhatsApp"}
                </a>
              </div>
            ))}
          </div>
        ) : mobile ? (
          <Link className="line-item quiet-day" to="/follow-ups">
            <BellRing />
            None due today
            <span>{s.overdue ? s.overdue + " overdue" : "Reminders"}</span>
          </Link>
        ) : (
          <Empty
            icon={BellRing}
            title="No follow-ups due today"
            text={
              s.overdue
                ? s.overdue + " earlier follow-ups still open."
                : "Return dates appear here on the day they are due."
            }
          >
            <Link className="secondary" to="/follow-ups">
              Review follow-ups
            </Link>
          </Empty>
        )}
      </section>
    </>
  ) : null;
  return (
    <>
      {s && mobile && detail && (
        <MetricDetail
          label={detail}
          s={s}
          first={first}
          last={last}
          close={() => inspect(undefined)}
        />
      )}
      <div className="page-title morning">
        <div>
          {!mobile && <small>Dashboard</small>}
          <h1 aria-label="Dashboard">
            Good {hour < 12 ? "morning" : hour < 17 ? "afternoon" : "evening"},
            Doctor
          </h1>
          {mobile && (
            <Link className="link add-walk-in" to="/appointments?walkin=1">
              <UserRoundPlus />
              Walk-in
            </Link>
          )}
        </div>
        <div className="actions">
          <PatientSearch />
          <button
            className="secondary alert-button"
            aria-label={"Notifications, " + count + " active items"}
            onClick={() => show(true)}
          >
            <BellRing />
            {count > 0 && <b>{count}</b>}
          </button>
        </div>
      </div>
      {alerts && (
        <Modal title="Clinic notifications" close={() => show(false)}>
          <div className="stack">
            <Link className="line-item" to="/appointments">
              {queue.data ? active.length : "…"} appointments remaining today{" "}
              <ChevronRight />
            </Link>
            <Link className="line-item" to="/follow-ups">
              {s?.dueToday.length ?? "…"} follow-ups today · {s?.overdue ?? "…"}{" "}
              overdue <ChevronRight />
            </Link>
            <h3>Next reminders</h3>
            {upcoming.data ? (
              upcoming.data.total ? (
                upcoming.data.reminders.map((r) => (
                  <Link
                    className="line-item"
                    key={r.id}
                    to={"/patients/" + r.patientId}
                  >
                    <div>
                      <strong>{r.patientName}</strong>
                      <small>
                        {date(r.dueAt, true)} · {r.channel}
                      </small>
                    </div>
                  </Link>
                ))
              ) : (
                <small>No reminders scheduled</small>
              )
            ) : (
              <Loading state={upcoming} />
            )}
          </div>
        </Modal>
      )}
      <div className="page-title">
        <div className="switch periods">
          {[
            ["day", "Today"],
            ["yesterday", "Yesterday"],
            ["week", "7 days"],
            ["month", "30 days"],
            ["custom", "Custom date"],
          ].map(([key, title]) => (
            <button
              key={key}
              aria-pressed={period === key}
              aria-label={title}
              onClick={() => {
                set(key);
                if (mobile) expand(true);
              }}
            >
              {mobile
                ? key === "month"
                  ? "30D"
                  : key === "week"
                    ? "7D"
                    : key === "custom"
                      ? "Custom"
                      : title
                : title}
            </button>
          ))}
        </div>
        {period === "custom" ? (
          <div className="visit-row period-input">
            <DateField
              label="From"
              defaultValue={from}
              min="1900-01-01"
              max={day}
              onChange={setFrom}
            />
            <DateField
              label="To"
              defaultValue={to}
              min={from || "1900-01-01"}
              max={day}
              onChange={setTo}
            />
          </div>
        ) : mobile ? null : (
          <small>
            Compared with the previous{" "}
            {period === "week"
              ? "7 days"
              : period === "month"
                ? "30 days"
                : "day"}
          </small>
        )}
      </div>
      {period === "custom" && (!from || !to) ? (
        <p>Enter both dates in DD/MM/YYYY format.</p>
      ) : s ? (
        <div className="stack">
          <div className="metrics">
            {cards.map(([name, value, Icon, hint], i) =>
              mobile ? (
                <button
                  type="button"
                  key={name}
                  className="card metric mobile-metric"
                  onClick={() => inspect(name)}
                  aria-label={name + " details"}
                  aria-haspopup="dialog"
                >
                  <span>
                    <Icon />
                    {name}
                  </span>
                  <span className="value">{value.toLocaleString("en-IN")}</span>
                  <small>{hint}</small>
                </button>
              ) : (
                <div className="card metric" key={name}>
                  <span className={"tile tone" + i}>
                    <Icon />
                  </span>
                  <div>
                    <span>{name}</span>
                    <div className="value">{value.toLocaleString("en-IN")}</div>
                    <small>{hint}</small>
                  </div>
                </div>
              ),
            )}
          </div>
          <div className="columns dash">
            {mobile ? (
              <>
                {todayRows}
                <section className="card mobile-analytics">
                  <button
                    type="button"
                    className="between analytics-toggle"
                    aria-expanded={expanded}
                    aria-controls="clinic-charts"
                    onClick={() => expand(!expanded)}
                  >
                    <span>
                      <ChartNoAxesCombined />
                      Analytics
                    </span>
                    <ChevronDown />
                  </button>
                  <div id="clinic-charts" hidden={!expanded}>
                    <button
                      type="button"
                      className="link"
                      onClick={() => inspect("Daily breakdown")}
                    >
                      Daily breakdown <ChevronRight />
                    </button>
                    {charts}
                  </div>
                </section>
              </>
            ) : (
              <>
                {charts}
                {todayRows}
              </>
            )}
          </div>
          <section className="card padded">
            <div className="between">
              <h2>
                Recent patients <small> · {s.patients} active</small>
              </h2>
              <Link to="/patients" className="link">
                View all <ChevronRight />
              </Link>
            </div>
            {s.recent.length ? (
              <div className="table-wrap recent-patients">
                <table>
                  <thead>
                    <tr>
                      <th>Patient</th>
                      <th>Mobile</th>
                      <th>Last visit</th>
                      <th>Visits</th>
                      <th></th>
                    </tr>
                  </thead>
                  <tbody>
                    {s.recent.map((p) => (
                      <tr key={p.id}>
                        <td>
                          <Identity {...p} />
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
            ) : (
              <Empty
                icon={UsersRound}
                title="Your directory is empty"
                text="Register your first patient to begin their visit history."
              >
                <Link className="secondary" to="/patients/new">
                  Register patient
                </Link>
              </Empty>
            )}
          </section>
        </div>
      ) : (
        <Loading state={stats} />
      )}
    </>
  );
}
