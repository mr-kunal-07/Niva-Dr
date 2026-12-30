import { useEffect, useState } from "react";

export type User = { email: string };
export type ClinicProfile = {
  whatsappNumber: string;
  clinicName: string;
  logo: string;
  version: number;
};
export type Session = { setup?: boolean; user?: User };
export type Fields = {
  name: string;
  phone: string;
  email: string;
  dob: string;
  gender: string;
  bloodGroup: string;
  address: string;
  allergies: string;
  conditions: string;
  treatments: string;
  archived: boolean;
  smsConsent: boolean;
  whatsappConsent: boolean;
};
export type Patient = Fields & {
  id: string;
  number: number;
  hasPhoto: boolean;
  createdAt: string;
  updatedAt: string;
  visitCount: number;
  lastVisit: string;
};
export type Visit = {
  id: string;
  visitedOn: string;
  createdAt: string;
  version: number;
  attachments: { id: string; name: string }[];
  amountPaid: string;
  paymentMethod: string;
  complaint: string;
  diagnosis: string;
  treatment: string;
  advice: string;
  notes: string;
  totalCharge: string;
  followUp: string;
};
export type Directory = { patients: Patient[]; total: number };
export type Profile = { patient: Patient; visits: Visit[] };
export type Point = {
  paid: number;
  label: string;
  patients: number;
  visits: number;
};
export type Summary = {
  paid: number;
  previousPaid: number;
  previousPatients: number;
  previousVisits: number;
  overdue: number;
  dueToday: Pick<Patient, "id" | "number" | "name" | "phone">[];
  patients: number;
  newPatients: number;
  visits: number;
  uniquePatients: number;
  followUps: number;
  trend: Point[];
  recent: Patient[];
};
export type Channel = "sms" | "whatsapp";
export type Reminder = {
  id: string;
  patientId: string;
  patientName: string;
  number: number;
  channel: Channel;
  dueAt: string;
  followUp: string;
  status: string;
  lastError: string;
};
export type Queue = {
  reminders: Reminder[];
  total: number;
  channels: Record<Channel, boolean>;
};

export async function api<T>(
  path: string,
  body?: unknown,
  method = body ? "POST" : "GET",
  signal?: AbortSignal,
): Promise<T> {
  const res = await fetch("/api/" + path, {
    method,
    signal,
    headers: {
      "X-Niva": "1",
      ...(body && !(body instanceof FormData)
        ? { "Content-Type": "application/json" }
        : {}),
    },
    body:
      body instanceof FormData ? body : body ? JSON.stringify(body) : undefined,
  });
  const data = await res.json();
  if (!res.ok) {
    if (res.status === 401 && path !== "login")
      window.dispatchEvent(new Event("expired"));
    throw new Error(data.error || "Could not complete your request.");
  }
  return data;
}
export function useAPI<T>(path: string | null, refresh = 0) {
  const [state, set] = useState<{
    path: string | null;
    data?: T;
    error?: string;
  }>({ path: null });
  const [tick, bump] = useState(0);
  useEffect(() => {
    if (!path) {
      set({ path: null });
      return;
    }
    const ac = new AbortController();
    api<T>(path, undefined, "GET", ac.signal)
      .then((data) => {
        if (!ac.signal.aborted) set({ data, path });
      })
      .catch((err) => {
        if (!ac.signal.aborted) set({ error: err.message, path });
      });
    return () => ac.abort();
  }, [path, refresh, tick]);
  return {
    ...(state.path === path ? state : {}),
    reload: () => bump((n) => n + 1),
    replace: (data: T) => set({ path, data }),
  };
}
export function useSave() {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  async function save(action: () => Promise<void>) {
    if (busy) return;
    setBusy(true);
    setError("");
    try {
      await action();
    } catch (e) {
      setError(e instanceof Error ? e.message : "Please try again.");
    } finally {
      setBusy(false);
    }
  }
  return { busy, error, save, setError };
}
export const patientID = (n: number) => "NV-" + String(n).padStart(4, "0");
export const initials = (s: string) =>
  s
    .replace(/^Dr\.?\s+/i, "")
    .trim()
    .split(/\s+/)
    .slice(0, 2)
    .map((v) => v[0])
    .join("")
    .toUpperCase();
export const istTime = (value: Date | string = new Date()) =>
  new Date(+new Date(value) + 19800000).toISOString().slice(0, 16);
export const today = (offset = 0) =>
  istTime(new Date(Date.now() + 86400000 * offset)).slice(0, 10);
const clinicTime = new Intl.DateTimeFormat("en-IN", {
  timeZone: "Asia/Kolkata",
  hour: "numeric",
  minute: "2-digit",
  hour12: true,
});
export function date(value: string, withTime = false) {
  if (!value) return "—";
  // Calendar dates are already local. Only timestamps need conversion to IST.
  const iso = value.length === 10 ? value : istTime(value).slice(0, 10);
  const display = iso.split("-").reverse().join("/");
  return withTime
    ? display + ", " + clinicTime.format(new Date(value))
    : display;
}
export function age(dob: string) {
  const now = today();
  return (
    Number(now.slice(0, 4)) -
    Number(dob.slice(0, 4)) -
    (now.slice(5) < dob.slice(5) ? 1 : 0)
  );
}
export function notify(message: string) {
  window.dispatchEvent(new CustomEvent("notify", { detail: message }));
}
