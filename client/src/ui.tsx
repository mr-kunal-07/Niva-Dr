import {
  useEffect,
  useRef,
  useId,
  useState,
  type ReactNode,
  type InputHTMLAttributes,
} from "react";
import { Link } from "react-router-dom";
import {
  AlertCircle,
  CheckCircle2,
  ChevronRight,
  ChevronLeft,
  Eye,
  EyeOff,
  X,
  type LucideIcon,
} from "lucide-react";
import { useMobile } from "./mobile";
import { patientID } from "./api";
import { PatientAvatar } from "./PatientPhoto";
export function Brand() {
  return (
    <div className="brand">
      <img src="/niva.svg" alt="" />
      Niva
    </div>
  );
}
export function ErrorBox({ error }: { error?: string }) {
  return error ? (
    <div role="alert" className="alert">
      <AlertCircle size={17} />
      {error}
    </div>
  ) : null;
}
export function Loading({
  state,
}: {
  state: { error?: string; reload: () => void };
}) {
  return state.error ? (
    <div className="loading">
      <ErrorBox error={state.error} />
      <button className="secondary" onClick={state.reload}>
        Try again
      </button>
    </div>
  ) : (
    <div className="skeleton" role="status" aria-label="Loading">
      <i />
      <i />
      <i />
    </div>
  );
}
export function Password({
  label,
  ...props
}: InputHTMLAttributes<HTMLInputElement> & { label: string }) {
  const [show, toggle] = useState(false);
  return (
    <label>
      {label}
      <span className="password">
        <input {...props} type={show ? "text" : "password"} />
        <button
          type="button"
          className="icon"
          aria-label={show ? "Hide password" : "Show password"}
          onClick={() => toggle(!show)}
        >
          {show ? <EyeOff /> : <Eye />}
        </button>
      </span>
    </label>
  );
}
export function Empty({
  icon: Icon,
  title,
  text,
  children,
}: {
  icon: LucideIcon;
  title: string;
  text: string;
  children?: ReactNode;
}) {
  return (
    <div className="empty">
      <span className="illustration" aria-hidden="true">
        <svg viewBox="0 0 112 60" fill="none">
          <path d="M5 49Q-5 22 35 21T78 7Q112 8 107 48Z" fill="#e4f6f0" />
          <path
            d="M3 49h106M17 21h8m-4-4v8m65 5h9m-4-4v8"
            stroke="#65b399"
            strokeWidth="1.8"
            strokeLinecap="round"
          />
          <rect
            x="36"
            y="8"
            width="40"
            height="44"
            rx="8"
            fill="white"
            stroke="#87c9b6"
            strokeWidth="1.6"
          />
        </svg>
        <Icon />
      </span>
      <h3>{title}</h3>
      <p>{text}</p>
      {children}
    </div>
  );
}
export function Identity({
  name,
  id,
  number,
  hasPhoto,
  updatedAt,
}: {
  name: string;
  id: string;
  number: number;
  hasPhoto?: boolean;
  updatedAt?: string;
}) {
  return (
    <Link className="identity" to={"/patients/" + id}>
      <PatientAvatar {...{ name, id, number, hasPhoto, updatedAt }} />
      <div>
        <strong>{name}</strong>
        <small>{patientID(number)}</small>
      </div>
    </Link>
  );
}
export function Modal({
  fullScreen = false,
  title,
  close,
  children,
}: {
  title: string;
  fullScreen?: boolean;
  close: () => void;
  children: ReactNode;
}) {
  const heading = useId();
  const sheet = useMobile() && !fullScreen;
  const drag = useRef<{ x: number; y: number } | null>(null);
  const ref = useRef<HTMLDialogElement>(null);
  useEffect(() => {
    const dialog = ref.current!;
    dialog.showModal();
    return () => dialog.close();
  }, []);
  return (
    <dialog
      ref={ref}
      className={sheet ? "phone-sheet" : undefined}
      onCancel={(e) => {
        e.preventDefault();
        close();
      }}
      aria-labelledby={heading}
    >
      <header
        onTouchStart={(e) => {
          drag.current = null;
          // Drag only action sheets. Closing a form must be deliberate.
          if (
            !sheet ||
            e.touches.length !== 1 ||
            (e.target as Element).closest("button") ||
            ref.current?.querySelector("form,input,textarea,select")
          )
            return;
          const t = e.touches[0];
          drag.current = { x: t.clientX, y: t.clientY };
        }}
        onTouchCancel={() => {
          drag.current = null;
        }}
        onTouchEnd={(e) => {
          const start = drag.current;
          drag.current = null;
          if (!start || !sheet || e.touches.length) return;
          const t = e.changedTouches[0];
          const dy = t.clientY - start.y;
          if (dy > 64 && dy > Math.abs(t.clientX - start.x) * 2) close();
        }}
      >
        <h2 id={heading}>{title}</h2>
        <button
          type="button"
          className="icon"
          onClick={close}
          aria-label="Close"
        >
          <X />
        </button>
      </header>
      {children}
    </dialog>
  );
}
export function Pager({
  page,
  total,
  limit,
  set,
}: {
  page: number;
  total: number;
  limit: number;
  set: (v: number) => void;
}) {
  return total <= limit ? null : (
    <div className="pager">
      <small>
        {(page - 1) * limit + 1}–{Math.min(page * limit, total)} of {total}
      </small>
      <button
        className="icon"
        disabled={page === 1}
        aria-label="Previous page"
        onClick={() => set(page - 1)}
      >
        <ChevronLeft />
      </button>
      <button
        className="icon"
        disabled={page * limit >= total}
        aria-label="Next page"
        onClick={() => set(page + 1)}
      >
        <ChevronRight />
      </button>
    </div>
  );
}
export function Toast() {
  const [message, set] = useState("");
  useEffect(() => {
    let timer: number;
    function show(e: Event) {
      set((e as CustomEvent).detail);
      clearTimeout(timer);
      timer = window.setTimeout(() => set(""), 3000);
    }
    window.addEventListener("notify", show);
    return () => {
      window.removeEventListener("notify", show);
      clearTimeout(timer);
    };
  }, []);
  return message ? (
    <div role="status" className="toast">
      <CheckCircle2 />
      {message}
    </div>
  ) : null;
}
