import { useEffect, useRef, useState } from "react";
import { Mic, Square, LoaderCircle } from "lucide-react";
import { useMobile } from "./mobile";
import {
  openVoiceMicrophone,
  streamClip,
  TinySpeech,
  type ModelState,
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

type Clip = Blob | Int16Array;
async function transcribe(blob: Clip, language: string, signal: AbortSignal) {
  const body = blob instanceof Blob ? await pcm(blob) : blob;
  if (signal.aborted) return "";
  const response = await fetch("/api/transcribe?language=" + language, {
    method: "POST",
    body: body as BodyInit,
    signal,
    headers: { "Content-Type": "application/octet-stream", "X-Niva": "1" },
  });
  if (response.status === 401) window.dispatchEvent(new Event("expired"));
  const result = await response.json();
  if (!response.ok)
    throw new Error(result.error || "Could not transcribe. Please try again.");
  return result.text as string;
}

// Also used for whole-clip local recognition if the audio worklet is unavailable.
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

type Capture =
  ReturnType<typeof recordClip> | Awaited<ReturnType<typeof streamClip>>;

type Phase =
  | "idle"
  | "opening"
  | "recording"
  | "finishing"
  | "recover"
  | "queued"
  | "processing";

export function useVisitVoice(language: string, suspended = false) {
  const [preferLocal, setLocal] = useState(() => {
    try {
      return localStorage.getItem("niva.dictation") !== "clinic";
    } catch {
      return true;
    }
  });
  const [state, setState] = useState<ModelState>("loading");
  const [attempt, retry] = useState(0);
  const engine = useRef<TinySpeech | null>(null);
  const local = preferLocal && language !== "auto";
  useEffect(() => {
    if (!local || suspended) return;
    setState("loading");
    const worker = new TinySpeech(language, setState);
    engine.current = worker;
    return () => {
      worker.dispose();
      engine.current = null;
    };
  }, [language, local, attempt, suspended]);
  function chooseLocal(enabled: boolean) {
    setLocal(enabled);
    try {
      localStorage.setItem("niva.dictation", enabled ? "tiny" : "clinic");
    } catch {
      /* This visit only. */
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
    local,
    engine,
    state,
    chooseLocal,
    retry: () => retry((n) => n + 1),
    fields,
    suspended,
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
  function queueClinic(blob: Clip, signal: AbortSignal) {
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

  async function start() {
    setError("");
    if (!navigator.mediaDevices?.getUserMedia) {
      fail(
        "Allow microphone access on HTTPS or localhost, or type your entry.",
      );
      return;
    }
    const controller = new AbortController();
    session.current = controller;
    const { signal } = controller;
    const engine = voice.local ? voice.engine.current : null;
    let stream: MediaStream | undefined;
    setStatus("opening");
    try {
      stream = await openVoiceMicrophone();
      if (signal.aborted) {
        stream.getTracks().forEach((t) => t.stop());
        return;
      }
      const result = engine?.begin(signal, setPreview);
      let rec: Capture | undefined;
      if (engine) {
        try {
          rec = await streamClip(stream, signal, engine);
        } catch {
          if (signal.aborted) {
            stream.getTracks().forEach((t) => t.stop());
            return;
          }
          // Some browsers cannot capture at 16 kHz. Decode after Stop.
        }
      }
      rec ??= recordClip(stream, signal);
      if (signal.aborted) {
        rec.stop();
        return;
      }
      recorder.current = rec;
      started.current = performance.now();
      setStatus("recording");
      const clip = await rec.clip;
      if (signal.aborted) return;
      recorder.current = null;
      if (!clip) {
        fail("Recording failed. Check the microphone and try again.");
        return;
      }
      if (!voice.local) {
        queueClinic(clip, signal);
        return;
      }
      setStatus("finishing");
      if (engine && result) {
        if (clip instanceof Blob) {
          const input = await pcm(clip);
          if (signal.aborted) return;
          for (let i = 0; i < input.length; i += 1600) {
            engine.push(
              Float32Array.from(input.subarray(i, i + 1600), (v) => v / 32768),
            );
          }
        }
        engine.finish();
        const text = await result;
        if (signal.aborted) return;
        setPreview("");
        if (text) {
          try {
            apply(text);
            reset();
          } catch (err) {
            fail(err instanceof Error ? err.message : "Please type the entry.");
          }
          return;
        }
      }
      confirmClinic(clip, "TinyASR returned no text.", signal);
    } catch {
      stream?.getTracks().forEach((t) => t.stop());
      if (!signal.aborted)
        fail("Check microphone access and try again, or type your entry.");
    }
  }

  function confirmClinic(blob: Clip, message: string, signal: AbortSignal) {
    recorder.current = null;
    setNotice(
      message +
        " Use Whisper on the clinic server? Recording expires in 60 seconds.",
    );
    setStatus("recover");
    const until = Date.now() + 60000;
    const expire = window.setTimeout(() => {
      if (!signal.aborted && recovery.current)
        fail("Recording discarded after one minute.");
    }, 60000);
    signal.addEventListener("abort", () => clearTimeout(expire), {
      once: true,
    });
    recovery.current = () => {
      clearTimeout(expire);
      if (Date.now() >= until) {
        fail("Recording discarded after one minute.");
        return;
      }
      queueClinic(blob, signal);
    };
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

      {!working && (
        <button
          type="button"
          className={"icon field-mic" + (recording ? " recording" : "")}
          title={action}
          aria-label={action}
          disabled={status === "idle" && (locked || voice.suspended)}
          onClick={
            recording
              ? () => {
                  recorder.current?.stop();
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
        (voice.local ? (
          <small className="speech-preview" role="status">
            {preview ||
              (voice.state === "failed"
                ? "Listening… Tap Stop to use Clinic or discard."
                : "Listening…")}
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
