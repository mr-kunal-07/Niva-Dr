import { useEffect, useState } from "react";
import { Download, Smartphone } from "lucide-react";
import { notify } from "./api";
import { useMobile } from "./mobile";
import "./install.css";

const apk = "/api/android/Niva-Clinic.apk";

export function InstallAPK() {
  const [available, setAvailable] = useState<boolean>();
  const [retry, setRetry] = useState(0);
  useEffect(() => {
    const controller = new AbortController();
    fetch(apk, { method: "HEAD", signal: controller.signal })
      .then((res) => {
        if (controller.signal.aborted) return;
        if (res.status === 401) window.dispatchEvent(new Event("expired"));
        setAvailable(
          res.ok &&
            res.headers.get("Content-Type") ===
              "application/vnd.android.package-archive",
        );
      })
      .catch(() => {
        if (!controller.signal.aborted) setAvailable(false);
      });
    return () => controller.abort();
  }, [retry]);

  if (!available) {
    return (
      <button
        className="secondary"
        type="button"
        disabled={available === undefined}
        onClick={() => {
          setAvailable(undefined);
          setRetry((n) => n + 1);
        }}
      >
        <Download />
        {available === false ? "Retry APK" : "Install APK"}
      </button>
    );
  }
  return (
    <a
      className="primary"
      href={apk}
      download="Niva-Clinic.apk"
      title="Download Niva Clinic for Android"
      onClick={() =>
        notify(
          "Open the downloaded APK on your Android phone to install Niva Clinic.",
        )
      }
    >
      <Download />
      Install APK
    </a>
  );
}

// A browser may offer installation before the user visits Profile. Hold only
// this one-shot browser event in memory, never a route, patient or session.
type InstallEvent = Event & {
  prompt: () => Promise<{ outcome?: "accepted" | "dismissed" } | undefined>;
};
let pending: InstallEvent | undefined;
let installed = false;

export function usePhoneInstall() {
  const mobile = useMobile();
  useEffect(() => {
    if (!mobile || !window.isSecureContext) return;
    function offer(event: Event) {
      if (typeof (event as InstallEvent).prompt !== "function") return;
      event.preventDefault();
      pending = event as InstallEvent;
    }
    function done() {
      installed = true;
      pending = undefined;
    }
    window.addEventListener("beforeinstallprompt", offer);
    window.addEventListener("appinstalled", done);
    const manifest = document.createElement("link");
    manifest.rel = "manifest";
    manifest.href = "/niva-manifest.json";
    const apple = document.createElement("link");
    apple.rel = "apple-touch-icon";
    apple.sizes = "180x180";
    apple.href = "/niva-apple.png";
    document.head.append(manifest, apple);
    if ("serviceWorker" in navigator) {
      navigator.serviceWorker
        .register("/sw.js", { scope: "/", updateViaCache: "none" })
        .catch(() => {
          // A restricted browser may block service workers. Menu help remains available.
        });
    }
    return () => {
      pending = undefined;
      manifest.remove();
      apple.remove();
      window.removeEventListener("beforeinstallprompt", offer);
      window.removeEventListener("appinstalled", done);
    };
  }, [mobile]);
}

function launched() {
  return (
    installed ||
    window.matchMedia("(display-mode: standalone)").matches ||
    Boolean((navigator as Navigator & { standalone?: boolean }).standalone)
  );
}
export function InstallApp() {
  const mobile = useMobile();
  const [hidden, hide] = useState(launched);
  const [help, show] = useState(false);
  const [busy, wait] = useState(false);
  useEffect(() => {
    const mode = matchMedia("(display-mode: standalone)");
    function update() {
      hide(launched());
    }
    function done() {
      hide(true);
    }
    mode.addEventListener("change", update);
    window.addEventListener("appinstalled", done);
    return () => {
      mode.removeEventListener("change", update);
      window.removeEventListener("appinstalled", done);
    };
  }, []);
  if (!mobile || hidden) return null;
  const apple =
    /iPhone|iPad|iPod/.test(navigator.userAgent) ||
    (navigator.platform === "MacIntel" && navigator.maxTouchPoints > 1);
  async function install() {
    const event = pending;
    if (!event) {
      show(!help);
      return;
    }
    pending = undefined;
    wait(true);
    try {
      const result = await event.prompt();
      if (result?.outcome === "dismissed") show(true);
    } catch {
      show(true);
    } finally {
      wait(false);
    }
  }
  return (
    <section className="card padded phone-install">
      <div className="between">
        <h2>
          <Smartphone />
          Niva on your phone
        </h2>
        <button
          type="button"
          className="secondary"
          onClick={install}
          disabled={busy}
          aria-expanded={help}
        >
          <Download />
          Install
        </button>
      </div>
      {help && (
        <p role="status">
          {!window.isSecureContext
            ? "Open the clinic’s HTTPS address on your phone before installing."
            : apple
              ? "Open this page in Safari, tap Share, then Add to Home Screen and Add."
              : "Open the browser menu and choose Install app or Add to Home screen if available."}
        </p>
      )}
      <small>
        A connection to the clinic is required. No records are saved for offline
        access.
      </small>
    </section>
  );
}
