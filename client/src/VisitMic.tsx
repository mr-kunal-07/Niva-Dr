import { useEffect, useRef, useState } from "react";
import { Mic, Square, LoaderCircle } from "lucide-react";
import { useMobile } from "./mobile";
import {
  installLocalSpeech,
  localSpeechStatus,
  type PackStatus,
  openVoiceMicrophone,
  speechLocale,
  startLiveSpeech,
  supportsLiveSpeech,
} from "./liveSpeech";

function RecordingMeter({
  stream,
  started,
}: {
  stream: MediaStream;
  started: number;
}) {
  const canvas = useRef<HTMLCanvasElement>(null);
  const [elapsed, setElapsed] = useState(0);
  useEffect(() => {
    const measure = () =>
      setElapsed(
        Math.min(30, Math.floor((performance.now() - started) / 1000)),
      );
    measure();
    const interval = window.setInterval(measure, 250);
    let audio: AudioContext | undefined;
    let frame = 0;
    const preview = canvas.current!;
    const ctx = preview.getContext("2d");
    try {
      if (ctx && window.AudioContext) {
        audio = new AudioContext();
        const analyser = audio.createAnalyser();
        analyser.fftSize = 512;
        audio.createMediaStreamSource(stream).connect(analyser);
        const samples = new Uint8Array(analyser.fftSize);
        const draw = () => {
          analyser.getByteTimeDomainData(samples);
          ctx.clearRect(0, 0, preview.width, preview.height);
          ctx.fillStyle = "#ae3634";
          for (let i = 0; i < 32; i++) {
            let peak = 0;
            for (let j = 0; j < 16; j++)
              peak = Math.max(peak, Math.abs(samples[i * 16 + j] - 128));
            const height = Math.min(38, 2 + peak * 1.65);
            ctx.fillRect(i * 6, (40 - height) / 2, 4, height);
          }
          frame = requestAnimationFrame(draw);
        };
        void audio.resume().catch(() => {
          preview.hidden = true;
        });
        draw();
      } else preview.hidden = true;
    } catch {
      // The live audio meter is optional. Continue recording without it.
      preview.hidden = true;
    }
    return () => {
      clearInterval(interval);
      cancelAnimationFrame(frame);
      void audio?.close().catch(() => {});
    };
  }, [stream, started]);
  return (
    <small className="recording-meter">
      <span role="status">Listening</span>
      <canvas ref={canvas} aria-hidden="true" width={192} height={40} />
      <span>0:{String(elapsed).padStart(2, "0")} / 0:30</span>
    </small>
  );
}

// Resample in the browser. No audio container, patient ID or filenames leave the form.
async function pcm(blob: Blob) {
  const ctx = new OfflineAudioContext(1, 1, 16000);
  const audio = await ctx.decodeAudioData(await blob.arrayBuffer());
  const channel = audio.getChannelData(0);
  const samples = new Int16Array(channel.length);
  for (let i = 0; i < channel.length; i++)
    samples[i] = Math.round(Math.min(1, Math.max(-1, channel[i])) * 32767);
  return samples;
}

async function transcribe(blob: Blob, language: string, signal: AbortSignal) {
  const body = await pcm(blob);
  if (signal.aborted) return "";
  const response = await fetch("/api/transcribe?language=" + language, {
    method: "POST",
    body,
    signal,
    headers: { "Content-Type": "application/octet-stream", "X-Niva": "1" },
  });
  if (response.status === 401) window.dispatchEvent(new Event("expired"));
  const result = await response.json();
  if (!response.ok)
    throw new Error(result.error || "Could not transcribe. Please try again.");
  return result.text as string;
}

// Both modes use the same recorder. In Live mode the cloned track is kept
// only in this field's memory and is never uploaded without a Clinic action.
function recordClip(stream: MediaStream, signal: AbortSignal) {
  const release = () => stream.getTracks().forEach((track) => track.stop());
  try {
    const rec = new MediaRecorder(stream);
    const chunks: Blob[] = [];
    let timer: number;
    const stop = () => {
      clearTimeout(timer);
      if (rec.state !== "inactive") rec.stop();
      release();
    };
    const clip = new Promise<Blob | null>((resolve) => {
      rec.ondataavailable = (e) => {
        if (e.data.size && !signal.aborted) chunks.push(e.data);
      };
      rec.onerror = () => {
        resolve(null);
        stop();
      };
      rec.onstop = () => {
        clearTimeout(timer);
        release();
        signal.removeEventListener("abort", stop);
        resolve(
          !signal.aborted && chunks.length
            ? new Blob(chunks, { type: rec.mimeType })
            : null,
        );
        chunks.length = 0;
      };
    });
    rec.start();
    signal.addEventListener("abort", stop, { once: true });
    timer = window.setTimeout(stop, 30000);
    return { stream, stop, clip };
  } catch (err) {
    release();
    throw err;
  }
}

type Capture = ReturnType<typeof recordClip>;

type Phase =
  | "idle"
  | "opening"
  | "recording"
  | "finishing"
  | "recover"
  | "queued"
  | "processing";

export function useVisitVoice(language: string) {
  const locale = speechLocale(language);
  const [preferLive, setPreferLive] = useState(() => {
    try {
      return localStorage.getItem("niva.dictation") !== "clinic";
    } catch {
      return true;
    }
  });
  const [pack, setPack] = useState<{
    locale: string;
    state: PackStatus | "failed";
  }>({ locale: "", state: "unavailable" });
  const [installing, setInstalling] = useState("");
  const canGoLive = supportsLiveSpeech && !!locale;
  const local = pack.locale === locale && pack.state === "available";
  const [blocked, setBlocked] = useState(() => {
    try {
      return sessionStorage.getItem("niva.speechUnavailable") || "";
    } catch {
      return "";
    }
  });
  // A browser can claim support and then fail every request. Do not keep
  // trying the same broken service in subsequent visits in this tab.
  const failed = blocked === locale + (local ? ":device" : ":network");
  const live = preferLive && canGoLive && !failed;
  const checking = preferLive && canGoLive && pack.locale !== locale;
  useEffect(() => {
    if (!canGoLive) return;
    let active = true;
    const finish = (state: PackStatus) => {
      if (!active) return;
      active = false;
      clearTimeout(timer);
      setPack({ locale, state });
    };
    const timer = window.setTimeout(() => finish("unavailable"), 1500);
    localSpeechStatus(locale).then(finish);
    return () => {
      active = false;
      clearTimeout(timer);
    };
  }, [locale, canGoLive]);
  function rememberFailure(key: string) {
    setBlocked(key);
    try {
      if (key) sessionStorage.setItem("niva.speechUnavailable", key);
      else sessionStorage.removeItem("niva.speechUnavailable");
    } catch {
      /* Still effective for this visit. */
    }
  }
  function serviceFailed() {
    rememberFailure(locale + (local ? ":device" : ":network"));
  }
  async function install() {
    if (installing || !locale) return;
    setInstalling(locale);
    const ok = await installLocalSpeech(locale);
    setPack({ locale, state: ok ? "available" : "failed" });
    setInstalling("");
    if (ok) {
      rememberFailure("");
      setPreferLive(true);
    }
  }
  function chooseLive(enabled: boolean) {
    if (enabled) rememberFailure("");
    setPreferLive(enabled);
    try {
      localStorage.setItem("niva.dictation", enabled ? "live" : "clinic");
    } catch {
      /* The selection still works for this visit. */
    }
  }
  const [fields, setFields] = useState<Record<string, Phase>>({});
  // Local Whisper accepts one request at a time. Recording is independent.
  const tail = useRef(Promise.resolve());
  function enqueue(job: () => Promise<void>) {
    tail.current = tail.current.then(job, job);
  }
  function update(name: string, phase: Phase) {
    setFields((previous) => ({ ...previous, [name]: phase }));
  }
  const phases = Object.values(fields);
  return {
    live,
    locale,
    canGoLive,
    chooseLive,
    serviceFailed,
    failed,
    local,
    install,
    installing: !!installing,
    checking,
    pack: pack.locale === locale ? pack.state : "unavailable",
    fields,
    update,
    enqueue,
    capturing: phases.some(
      (p) => p === "opening" || p === "recording" || p === "finishing",
    ),
    pending: phases.some((p) => p !== "idle"),
  };
}

export function VisitMic({
  name,
  title,
  locked,
  voice,
  language,
  children,
  onText,
}: {
  name: string;
  title: string;
  locked: boolean;
  voice: ReturnType<typeof useVisitVoice>;
  language: string;
  children: React.ReactNode;
  onText: (name: string, text: string) => void;
}) {
  const status = voice.fields[name] ?? "idle";
  const setStatus = (phase: Phase) => voice.update(name, phase);

  const [preview, setPreview] = useState("");
  const liveStop = useRef<(() => void) | null>(null);
  const recovery = useRef<(() => void) | null>(null);
  const [notice, setNotice] = useState("");
  const [error, setError] = useState("");
  const region = useRef<HTMLDivElement>(null);
  const session = useRef<AbortController | null>(null);
  const recorder = useRef<Capture | null>(null);
  const started = useRef(0);
  const mobile = useMobile();
  useEffect(() => () => session.current?.abort(), []);
  function reset() {
    session.current?.abort();
    session.current = null;
    recorder.current = null;
    liveStop.current = null;
    recovery.current = null;
    setNotice("");
    setPreview("");
    setStatus("idle");
    setError("");
  }
  function fail(message: string) {
    reset();
    setError(message);
  }
  function queueClinic(blob: Blob, signal: AbortSignal) {
    if (signal.aborted) return;
    recovery.current = null;
    setNotice("");
    setStatus("queued");
    voice.enqueue(async () => {
      if (signal.aborted) return;
      setStatus("processing");
      try {
        const text = await transcribe(blob, language, signal);
        if (signal.aborted) return;
        apply(text);
        reset();
      } catch (err) {
        if (!signal.aborted)
          fail(
            err instanceof Error && err.name === "Error"
              ? err.message
              : "Could not read the recording. Try again or type the entry.",
          );
      }
    });
  }

  async function startClinic(reason?: string) {
    if (!navigator.mediaDevices?.getUserMedia || !window.MediaRecorder) {
      fail(
        "Use HTTPS or localhost with microphone support, or type your entry.",
      );
      return;
    }
    const controller = new AbortController();
    session.current = controller;
    const { signal } = controller;
    setStatus("opening");
    try {
      const stream = await openVoiceMicrophone();
      if (signal.aborted) {
        stream.getTracks().forEach((t) => t.stop());
        return;
      }
      const rec = recordClip(stream, signal);
      recorder.current = rec;
      started.current = performance.now();
      if (reason)
        setNotice(reason + " Clinic is listening. Tap Stop when finished.");
      setStatus("recording");
      const blob = await rec.clip;
      if (signal.aborted) return;
      if (!blob) fail("Recording failed. Please try again.");
      else if (reason) confirmClinic(blob, reason, signal);
      else queueClinic(blob, signal);
    } catch {
      if (!signal.aborted)
        fail(
          "Microphone unavailable. Allow microphone access or type your entry.",
        );
    }
  }

  async function offerClip(
    backup: Capture,
    message: string,
    signal: AbortSignal,
  ) {
    // If Live disconnected mid-sentence the recorder continues until Stop.
    // The 30-second recording limit applies to the entire original clip.
    liveStop.current = null;
    recorder.current = backup;
    setPreview("");
    setNotice(message + " Still recording. Tap Stop when finished.");
    const blob = await backup.clip;
    if (signal.aborted) return;
    recorder.current = null;
    if (!blob) {
      fail(message + " Try recording in Clinic mode.");
      return;
    }
    confirmClinic(blob, message, signal);
  }

  function confirmClinic(blob: Blob, message: string, signal: AbortSignal) {
    recorder.current = null;
    setNotice(
      message +
        " Send this recording to the clinic server? It expires in 60 seconds.",
    );
    setStatus("recover");
    const expire = window.setTimeout(() => {
      if (!signal.aborted && recovery.current)
        fail("Recording discarded after one minute.");
    }, 60000);
    signal.addEventListener("abort", () => clearTimeout(expire), {
      once: true,
    });
    recovery.current = () => {
      clearTimeout(expire);
      queueClinic(blob, signal);
    };
  }

  function start() {
    setError("");
    if (!voice.live) {
      void startClinic();
      return;
    }
    const controller = new AbortController();
    session.current = controller;
    const { signal } = controller;
    let backup: Capture | undefined;
    setStatus("opening");
    try {
      const stop = startLiveSpeech(voice.locale, voice.local, signal, {
        listening: (stream) => {
          started.current = performance.now();
          if (stream && window.MediaRecorder) {
            try {
              backup = recordClip(stream.clone(), signal);
            } catch {
              /* Live can still run on browsers without recording support. */
            }
          }
          setStatus("recording");
        },
        preview: setPreview,
        finishing: () => {
          backup?.stop();
          setStatus("finishing");
        },
        complete: (text) => {
          reset();
          try {
            apply(text);
          } catch (err) {
            setError(
              err instanceof Error ? err.message : "Try recording again.",
            );
          }
        },
        error: (message, useClinic, listened) => {
          if (!useClinic) {
            fail(message);
            return;
          }
          voice.serviceFailed();
          if (backup) {
            void offerClip(backup, message, signal);
          } else if (!listened) {
            reset();
            void startClinic(message);
          } else {
            fail(message + " Record again using Clinic.");
          }
        },
      });
      if (!signal.aborted && !recorder.current) liveStop.current = stop;
    } catch {
      reset();
      voice.serviceFailed();
      void startClinic("The browser could not start live speech.");
    }
  }
  function apply(text: string) {
    const input = region.current!.closest("form")!.elements.namedItem(name) as
      HTMLInputElement | HTMLTextAreaElement;
    const value = text.trim();
    if (!value) throw new Error("No speech detected. Try again.");
    const next = [input.value.trim(), value].filter(Boolean).join(" ");
    if (next.length > 4000) {
      throw new Error("Shorten this entry to 4,000 characters or less.");
    }
    onText(name, next);
  }
  const recording = status === "recording";
  const working = status !== "idle" && !recording;
  useEffect(() => {
    if (recording && mobile)
      region.current?.scrollIntoView({ block: "nearest" });
  }, [recording, mobile]);
  const suffix = mobile ? " " + title : "";
  const action = recording ? "Stop recording" + suffix : "Dictate " + title;
  return (
    <div className="voice-field" ref={region}>
      {children}
      {/* The service can finish on a pause just before the user taps Stop.
          Keep Discard away from the Stop target so the clip survives that tap. */}
      {!working && (
        <button
          type="button"
          className={"icon field-mic" + (recording ? " recording" : "")}
          title={action}
          aria-label={action}
          disabled={
            status === "idle" && (locked || voice.checking || voice.installing)
          }
          onClick={
            recording
              ? () => {
                  if (liveStop.current) liveStop.current();
                  else recorder.current?.stop();
                }
              : start
          }
        >
          {recording ? <Square /> : <Mic />}
        </button>
      )}
      {notice && (
        <small className="speech-preview" role="status">
          {notice}
        </small>
      )}
      {status === "recover" && (
        <div className="speech-retry">
          <button
            type="button"
            className="link"
            onClick={() => recovery.current?.()}
          >
            Use Clinic
          </button>
          <button type="button" className="link" onClick={reset}>
            Discard
          </button>
        </div>
      )}
      {recording &&
        !notice &&
        (voice.live ? (
          <small className="speech-preview" role="status">
            {preview || "Listening…"}
          </small>
        ) : mobile && recorder.current ? (
          <RecordingMeter
            stream={recorder.current.stream}
            started={started.current}
          />
        ) : (
          <small role="status">Listening… Tap stop when finished.</small>
        ))}
      {working && status !== "recover" && (
        <div className="speech-retry">
          <small role="status">
            <LoaderCircle className="spin" />{" "}
            {status === "opening"
              ? "Waiting for microphone…"
              : status === "finishing"
                ? "Finishing…"
                : status === "queued"
                  ? "Waiting to transcribe…"
                  : "Transcribing…"}
          </small>
          <button
            type="button"
            className="link"
            aria-label={"Discard dictation" + suffix}
            onClick={reset}
          >
            Discard
          </button>
        </div>
      )}
      {error && (
        <small role="alert" className="danger">
          {error}
        </small>
      )}
    </div>
  );
}
