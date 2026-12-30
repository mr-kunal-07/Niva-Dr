import { Link } from "react-router-dom";
import {
  ChevronRight,
  Phone,
  MessageCircle,
  Stethoscope,
  IndianRupee,
} from "lucide-react";
import { date, age, patientID, type Patient, type Visit } from "./api";
import { PatientAvatar } from "./PatientPhoto";
import { Empty } from "./ui";
import "./mobile-patients.css";
export const patientTabs = ["Visits", "Details", "Reports", "Payments"];
export function PatientTabs({
  tab,
  change,
}: {
  tab: number;
  change: (i: number) => void;
}) {
  return (
    <div className="phone-tabs" role="group" aria-label="Patient sections">
      {patientTabs.map((name, i) => (
        <button key={i} aria-pressed={i === tab} onClick={() => change(i)}>
          {name}
        </button>
      ))}
    </div>
  );
}
const cash = (n: number) =>
  "₹" +
  (n / 100).toLocaleString("en-IN", {
    minimumFractionDigits: n % 100 === 0 ? 0 : 2,
    maximumFractionDigits: 2,
  });
const paise = (s: string) => Math.round(Number(s) * 100);
export function PatientTotals({ p, visits }: { p: Patient; visits: Visit[] }) {
  const paid = visits.reduce((sum, v) => sum + paise(v.amountPaid), 0);
  const pending = visits.reduce(
    (sum, v) =>
      sum + (v.amountPaid ? paise(v.totalCharge) - paise(v.amountPaid) : 0),
    0,
  );
  return (
    <div className="phone-totals card">
      {[
        ["Visits", p.visitCount],
        ["Paid", cash(paid)],
        ["Balance", cash(pending)],
      ].map(([label, value]) => (
        <div key={label}>
          <small>{label}</small>
          <strong>{value}</strong>
        </div>
      ))}
    </div>
  );
}
export function MobilePatientRow({ p }: { p: Patient }) {
  const path = "/patients/" + p.id;
  return (
    <article>
      <Link className="patient-entry" to={path}>
        <PatientAvatar {...p} />
        <div>
          <strong>{p.name}</strong>
          <small>
            {patientID(p.number)} · {age(p.dob)} yrs
            {p.gender === "Unspecified" ? "" : " · " + p.gender}
          </small>
          <small>{p.phone}</small>
        </div>
        <ChevronRight />
      </Link>
      <div className="between">
        <small>
          {p.visitCount
            ? date(p.lastVisit) +
              " · " +
              p.visitCount +
              (p.visitCount === 1 ? " visit" : " visits")
            : "No visits yet"}
        </small>
        {!p.archived && (
          <div className="phone-options">
            <a href={"tel:" + p.phone} aria-label={"Call " + p.name}>
              <Phone />
            </a>
            <a
              target="_blank"
              rel="noreferrer"
              href={"https://wa.me/" + p.phone.replace(/\D/g, "")}
              aria-label={"WhatsApp " + p.name}
            >
              <MessageCircle />
            </a>
            <Link
              to={path + "?visit=1"}
              aria-label={"Record visit for " + p.name}
            >
              <Stethoscope />
            </Link>
          </div>
        )}
      </div>
    </article>
  );
}
export function MobilePayments({
  visits,
  edit,
}: {
  visits: Visit[];
  edit?: (v: Visit) => void;
}) {
  const rows = visits.filter((v) => v.totalCharge);
  return (
    <section className="card padded stack">
      <h2>Payments</h2>
      {rows.length ? (
        <>
          <small>
            Totals include recorded payments only. Unknown payments are excluded
            from the balance.
          </small>
          {rows.map((v) => (
            <article key={v.id} className="phone-bill">
              <div className="between">
                <strong>{date(v.visitedOn)}</strong>
                {edit && (
                  <button className="link" onClick={() => edit(v)}>
                    Edit payment
                  </button>
                )}
              </div>
              <p>{v.complaint}</p>
              <div className="between wrap">
                <small>Charge {cash(paise(v.totalCharge))}</small>
                <small>
                  {v.amountPaid
                    ? "Paid " +
                      cash(paise(v.amountPaid)) +
                      " " +
                      v.paymentMethod
                    : "Payment unknown"}
                </small>
                {v.amountPaid && (
                  <strong>
                    Balance {cash(paise(v.totalCharge) - paise(v.amountPaid))}
                  </strong>
                )}
              </div>
            </article>
          ))}
        </>
      ) : (
        <Empty
          icon={IndianRupee}
          title="No charges"
          text="Charges and payments from saved visits appear here."
        />
      )}
    </section>
  );
}
