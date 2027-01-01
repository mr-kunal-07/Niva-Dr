import { useEffect, useRef, useState } from "react";
import { Mic, Square, LoaderCircle, X } from "lucide-react";
import { useMobile } from "./mobile";
import {
  hasLocalSpeech,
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

type Phase =
  "idle" | "opening" | "recording" | "finishing" | "queued" | "processing";

export function useVisitVoice(language: string) {
  const locale = speechLocale(language);
  const [preferLive, setPreferLive] = useState(() => {
    try {
      return localStorage.getItem("niva.dictation") !== "clinic";
    } catch {
      return true;
    }
  });
  const [localLocale, setLocalLocale] = useState("");
  const canGoLive = supportsLiveSpeech && !!locale;
  const live = preferLive && canGoLive;
  useEffect(() => {
    if (!live) return;
    let active = true;
    hasLocalSpeech(locale).then((ok) => {
      if (active) setLocalLocale(ok ? locale : "");
    });
    return () => {
      active = false;
    };
  }, [live, locale]);
  function chooseLive(enabled: boolean) {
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
    setPreferLive,
    local: locale === localLocale,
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
  const [error, setError] = useState("");
  const region = useRef<HTMLDivElement>(null);
  const session = useRef<AbortController | null>(null);
  const recorder = useRef<MediaRecorder | null>(null);
  const started = useRef(0);
  const mobile = useMobile();

  useEffect(() => () => session.current?.abort(), []);
  function reset() {
    session.current?.abort();
    session.current = null;
    recorder.current = null;
    liveStop.current = null;
    setPreview("");
    setStatus("idle");
    setError("");
  }
  async function start() {
    setError("");
    if (voice.live) {
      const controller = new AbortController();
      session.current = controller;
      setStatus("opening");
      try {
        const stop = startLiveSpeech(
          voice.locale,
          voice.local,
          controller.signal,
          {
            listening: () => setStatus("recording"),
            preview: setPreview,
            finishing: () => setStatus("finishing"),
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
            error: (message, useClinic) => {
              reset();
              if (useClinic) voice.setPreferLive(false);
              setError(message);
            },
          },
        );
        if (!controller.signal.aborted) liveStop.current = stop;
      } catch {
        reset();
        voice.setPreferLive(false);
        setError(
          "Live speech unavailable. Tap the mic again to use Clinic mode.",
        );
      }
      return;
    }
    if (!navigator.mediaDevices?.getUserMedia || !window.MediaRecorder) {
      setError(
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
      const release = () => stream.getTracks().forEach((t) => t.stop());
      if (signal.aborted) {
        release();
        return;
      }
      signal.addEventListener("abort", release, { once: true });
      const rec = new MediaRecorder(stream);
      recorder.current = rec;
      const chunks: Blob[] = [];
      rec.ondataavailable = (e) => {
        if (e.data.size) chunks.push(e.data);
      };
      rec.onerror = () => {
        if (!signal.aborted) {
          reset();
          setError("Recording failed. Please try again.");
        }
      };
      rec.onstop = () => {
        release();
        clearTimeout(timer);
        if (signal.aborted) return;
        setStatus("queued");
        voice.enqueue(async () => {
          if (signal.aborted) return;
          setStatus("processing");
          try {
            const text = await transcribe(
              new Blob(chunks, { type: rec.mimeType }),
              language,
              signal,
            );
            if (signal.aborted) return;
            apply(text);
            reset();
          } catch (err) {
            if (signal.aborted) return;
            reset();
            setError(
              err instanceof Error && err.name === "Error"
                ? err.message
                : "Could not read the recording. Try again or type the entry.",
            );
          }
        });
      };
      rec.start();
      started.current = performance.now();
      setStatus("recording");
      const timer = window.setTimeout(() => {
        if (rec.state === "recording") rec.stop();
      }, 30000);
      signal.addEventListener(
        "abort",
        () => {
          clearTimeout(timer);
          if (rec.state === "recording") rec.stop();
        },
        { once: true },
      );
    } catch {
      if (!signal.aborted) {
        reset();
        setError(
          "Microphone unavailable. Allow microphone access or type your entry.",
        );
      }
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
  const working =
    status === "opening" ||
    status === "finishing" ||
    status === "queued" ||
    status === "processing";
  useEffect(() => {
    if (recording && mobile)
      region.current?.scrollIntoView({ block: "nearest" });
  }, [recording, mobile]);
  const suffix = mobile ? " " + title : "";
  const action = recording
    ? "Stop recording" + suffix
    : working
      ? "Discard dictation" + suffix
      : "Dictate " + title;
  return (
    <div className="voice-field" ref={region}>
      {children}
      <button
        type="button"
        className={"icon field-mic" + (recording ? " recording" : "")}
        title={action}
        aria-label={action}
        disabled={status === "idle" && locked}
        onClick={
          recording
            ? () => {
                if (liveStop.current) liveStop.current();
                else if (recorder.current?.state === "recording")
                  recorder.current.stop();
              }
            : status === "idle"
              ? start
              : reset
        }
      >
        {recording ? <Square /> : status === "idle" ? <Mic /> : <X />}
      </button>
      {recording &&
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
      {working && (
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
      )}
      {error && (
        <small role="alert" className="danger">
          {error}
        </small>
      )}
    </div>
  );
}
