import { useEffect, useState, type FormEvent } from "react";
import { createRoot } from "react-dom/client";
import {
  BrowserRouter,
  Routes,
  Route,
  NavLink,
  Navigate,
  useNavigate,
  useLocation,
  Link,
} from "react-router-dom";
import {
  ArrowRight,
  PanelLeftClose,
  PanelLeftOpen,
  CalendarClock,
  BellRing,
  CalendarDays,
  LayoutGrid,
  LoaderCircle,
  CircleUserRound,
  UsersRound,
  LockKeyhole,
  Plus,
} from "lucide-react";
import {
  api,
  date,
  today,
  useAPI,
  useSave,
  notify,
  type User,
  type Session,
  type ClinicProfile,
} from "./api";
import { Brand, Toast, Password, ErrorBox, Loading } from "./ui";
import { ProfilePage } from "./Profile";
import { Dashboard } from "./Dashboard";
import { Patients, PatientForm, PatientProfile } from "./Patients";
import { FollowUps } from "./FollowUps";
import "@fontsource-variable/inter";
import "@fontsource-variable/manrope";
import "./styles.css";
import "./workflow.css";
import { useMobile, usePhoneViewport } from "./mobile";
import "./phone.css";
import { usePhoneInstall } from "./InstallApp";
import { Appointments, PublicBooking } from "./Appointments";

type WithAccount = { user: User; update: (u: User) => void };
function Auth({
  setup,
  update,
}: {
  setup: boolean;
  update: (u: User) => void;
}) {
  const { busy, save, error } = useSave();
  function submit(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const body = Object.fromEntries(new FormData(e.currentTarget));
    save(async () => update(await api<User>(setup ? "setup" : "login", body)));
  }
  return (
    <main className="auth">
      <div className="scene">
        <Brand />
        <div className="story">
          <h2>
            Patient care,
            <br />
            in one place.
          </h2>
        </div>
      </div>
      <section className="access">
        <div className="login">
          <Brand />
          <div className="overline">
            <span />
            Clinic portal
          </div>
          <h1>{setup ? "Create your account" : "Welcome back"}</h1>
          <p>
            {setup
              ? "Set up secure access to your clinic."
              : "Sign in to manage your patients and follow-ups."}
          </p>
          <form onSubmit={submit}>
            <label>
              Email ID
              <input
                required
                name="email"
                type="email"
                autoComplete="username"
                placeholder="doctor@clinic.com"
                maxLength={254}
              />
            </label>
            <Password
              required
              label="Password"
              name="password"
              placeholder={
                setup ? "At least 12 characters" : "Enter your password"
              }
              minLength={setup ? 12 : 1}
              autoComplete={setup ? "new-password" : "current-password"}
            />
            <ErrorBox error={error} />
            <button className="primary" disabled={busy}>
              {setup ? "Create account" : "Sign in"}
              {busy ? <LoaderCircle className="spin" /> : <ArrowRight />}
            </button>
          </form>
          <div className="secure">
            <LockKeyhole size={15} />
            {setup ? "Private access for your clinic" : "Secure doctor sign-in"}
          </div>
        </div>
      </section>
    </main>
  );
}
const menu = [
  { to: "/", label: "Dashboard", icon: LayoutGrid },
  { to: "/appointments", label: "Appointments", icon: CalendarClock },
  { to: "/patients", label: "Patients", icon: UsersRound },
  { to: "/follow-ups", label: "Follow-ups", icon: BellRing },
  { to: "/profile", label: "Profile", icon: CircleUserRound },
];
function Shell({ user, update, logout }: WithAccount & { logout: () => void }) {
  const [compact, toggle] = useState(
    () => localStorage.getItem("niva-sidebar") === "compact",
  );
  const mobile = useMobile();
  const navLabel = (to: string, label: string) =>
    mobile && to === "/appointments"
      ? "Calendar"
      : mobile && to === "/"
        ? "Home"
        : label;
  const path = useLocation().pathname;
  const profile = useAPI<ClinicProfile>("profile");
  const clinic = profile.data;
  const { save, busy, error } = useSave();
  const navigate = useNavigate();
  useEffect(() => {
    window.scrollTo(0, 0);
  }, [path]);
  function signOut() {
    save(async () => {
      await api("logout", {});
      notify("");
      navigate("/login", { replace: true });
      logout();
    });
  }
  return (
    <div className={compact ? "shell compact" : "shell"}>
      <aside className="sidebar">
        <div className="nav-head">
          <Brand />
          <button
            type="button"
            className="icon"
            aria-label={compact ? "Expand sidebar" : "Collapse sidebar"}
            title={compact ? "Expand sidebar" : "Collapse sidebar"}
            onClick={() => {
              toggle(!compact);
              localStorage.setItem(
                "niva-sidebar",
                compact ? "full" : "compact",
              );
            }}
          >
            {compact ? <PanelLeftOpen /> : <PanelLeftClose />}
          </button>
        </div>
        <nav>
          {menu.map(({ to, label, icon: Icon }) => (
            <NavLink
              aria-label={navLabel(to, label)}
              title={label}
              key={to}
              to={to}
              end={to === "/"}
            >
              <Icon />
              <span>{navLabel(to, label)}</span>
            </NavLink>
          ))}
        </nav>
      </aside>
      <div className="workspace">
        <header className="topbar">
          <Link
            className="clinic"
            to="/profile"
            title={clinic?.clinicName || "Clinic profile"}
          >
            <div
              className={clinic?.logo ? "mini-mark custom-logo" : "mini-mark"}
            >
              <img src={clinic?.logo || "/niva.svg"} alt="" />
            </div>
            <strong>{clinic?.clinicName || "Clinic portal"}</strong>
          </Link>
          <span className="today">
            <CalendarDays />
            {date(today())}
          </span>
          {path !== "/patients/new" && (
            <Link className="primary" to="/patients/new">
              <Plus />
              Add patient
            </Link>
          )}
        </header>
        <main className="content">
          <ErrorBox error={error} />
          <Routes>
            <Route path="/" element={<Dashboard />} />
            <Route path="/appointments" element={<Appointments />} />
            <Route path="/patients" element={<Patients />} />
            <Route path="/patients/new" element={<PatientForm />} />
            <Route
              path="/patients/:id"
              element={<PatientProfile key={path} />}
            />
            <Route
              path="/patients/:id/edit"
              element={<PatientProfile edit key={path} />}
            />
            <Route path="/follow-ups" element={<FollowUps clinic={clinic} />} />
            <Route
              path="/profile"
              element={
                <ProfilePage
                  profile={profile}
                  user={user}
                  update={update}
                  onLogout={signOut}
                  loggingOut={busy}
                />
              }
            />
            <Route
              path="/settings"
              element={<Navigate to="/profile" replace />}
            />
            <Route path="*" element={<Navigate to="/" replace />} />
          </Routes>
        </main>
      </div>
    </div>
  );
}
function App() {
  usePhoneViewport();
  usePhoneInstall();
  const session = useAPI<Session>("session");
  const [local, setLocal] = useState<Session>();
  const current = local ?? session.data;
  useEffect(() => {
    if (!current?.user) return;
    const check = async () => {
      try {
        const status = await api<Session>("session");
        if (!status.user) window.dispatchEvent(new Event("expired"));
      } catch {
        /* No additional patient data is available offline. */
      }
    };
    const timer = window.setInterval(check, 60000);
    window.addEventListener("focus", check);
    return () => {
      clearInterval(timer);
      window.removeEventListener("focus", check);
    };
  }, [current?.user]);
  useEffect(() => {
    const expire = () => {
      setLocal({});
      notify("Session expired. Sign in again.");
    };
    const restore = (e: PageTransitionEvent) => {
      if (e.persisted) location.reload();
    };
    window.addEventListener("expired", expire);
    window.addEventListener("pageshow", restore);
    return () => {
      window.removeEventListener("expired", expire);
      window.removeEventListener("pageshow", restore);
    };
  }, []);
  const update = (user: User) => setLocal({ user });
  if (!current) return <Loading state={session} />;
  return (
    <>
      {current.user ? (
        <Shell
          user={current.user}
          update={update}
          logout={() => setLocal({})}
        />
      ) : (
        <Auth setup={!!current.setup} update={update} />
      )}
      <Toast />
    </>
  );
}
createRoot(document.getElementById("root")!).render(
  <BrowserRouter>
    <Routes>
      <Route path="/book/:token" element={<PublicBooking />} />
      <Route path="*" element={<App />} />
    </Routes>
  </BrowserRouter>,
);
