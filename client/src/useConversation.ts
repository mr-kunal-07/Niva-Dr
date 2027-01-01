import { useEffect, useRef, useState } from "react";
import { captureFrames, openVoiceMicrophone, TinySpeech } from "./liveSpeech";

type Phase = "idle" | "opening" | "recording" | "finishing";
type Session = {
  stop: (warning?: string) => void;
  cancel: () => void;
};
const seconds = 15 * 60;
const textLimit = 32000;
const tooLong =
  "Transcript limit reached. Shorten it to 32,000 characters before continuing.";

// A single mixed microphone stream, with no speaker attribution. Keep the
// visit form and its autosave entirely separate from the review transcript.
export function useConversation(language: string) {
  const active = useRef<Session | null>(null);
  const [phase, setPhase] = useState<Phase>("idle");
  const [elapsed, setElapsed] = useState(0);
  const [error, setError] = useState("");
  const [text, setText] = useState("");
  const [preview, setPreview] = useState("");
  useEffect(() => () => active.current?.cancel(), [language]);

  async function start() {
    if (active.current) return;
    if (text.length >= textLimit) return setError(tooLong);
    if (!["en", "hi"].includes(language))
      return setError("Select English or Hindi for on-device recording.");
    if (!navigator.mediaDevices?.getUserMedia || !window.AudioContext)
      return setError(
        "Use a browser with microphone access over HTTPS, or type the transcript.",
      );

    const controller = new AbortController();
    const { signal } = controller;
    const append = (words: string) =>
      words ? [text.trimEnd(), words].filter(Boolean).join("\n") : text;
    let engine: TinySpeech | undefined;
    let stream: MediaStream | undefined;
    let capture: Awaited<ReturnType<typeof captureFrames>> | undefined;
    let interval: number | undefined;
    let stable = text;
    let warning = "";
    let stopping = false;

    function finish(value: string, message = "") {
      if (signal.aborted) return;
      controller.abort();
      clearTimeout(opening);
      clearInterval(interval);
      stream?.getTracks().forEach((track) => track.stop());
      engine?.dispose();
      active.current = null;
      setPhase("idle");
      setText(value);
      setPreview("");
      setError(message);
    }
    function stop(reason = "") {
      if (stopping || signal.aborted) return;
      stopping = true;
      if (!capture) return finish(text, reason);
      warning = reason;
      clearInterval(interval);
      setPhase("finishing");
      capture.stop();
    }

    const opening = window.setTimeout(
      () =>
        finish(
          text,
          "Microphone did not start. Check permissions and try again.",
        ),
      45000,
    );
    active.current = { stop, cancel: () => finish(text) };
    setPhase("opening");
    setElapsed(0);
    setPreview(text);
    setError("");

    const background = () =>
      stop(
        "Recording stopped when you left this screen. Review what was captured.",
      );
    document.addEventListener(
      "visibilitychange",
      () => {
        if (document.hidden) background();
      },
      { signal },
    );
    window.addEventListener("pagehide", background, { signal });
    if (document.hidden) return background();

    try {
      stream = await openVoiceMicrophone();
      if (signal.aborted) {
        stream.getTracks().forEach((track) => track.stop());
        return;
      }
      engine = new TinySpeech(language, (state) => {
        if (state === "failed")
          finish(
            stable,
            "TinyASR could not finish. Check any confirmed words or type the transcript.",
          );
      });
      if (signal.aborted) return;
      const result = engine.begin(
        signal,
        (words) => setPreview(append(words)),
        (words) => {
          stable = append(words);
          setText(stable);
          if (stable.length >= textLimit) stop(tooLong);
        },
      );
      // TinyASR's streaming decoder handles pauses and commits sentences
      // continuously. Do not cut the stream into 30-second dictation clips.
      capture = await captureFrames(stream, signal, seconds, (frame) => {
        engine!.push(frame);
        if (engine!.behind)
          stop("Transcription fell behind. Review the text before resuming.");
      });
      if (signal.aborted) return;
      clearTimeout(opening);
      setPhase("recording");
      const started = performance.now();
      interval = window.setInterval(() => {
        setElapsed(
          Math.min(seconds, Math.floor((performance.now() - started) / 1000)),
        );
      }, 500);
      const interrupted = await capture.ended;
      if (signal.aborted) return;
      stopping = true;
      clearInterval(interval);
      setPhase("finishing");
      engine.finish();
      const words = await result;
      const final = words ? append(words) : stable;
      finish(
        final,
        warning ||
          interrupted ||
          (final.length > textLimit
            ? tooLong
            : words
              ? ""
              : "No speech detected. Move the microphone closer or type the transcript."),
      );
    } catch {
      finish(
        stable,
        stream
          ? "Could not capture audio on this device. Try another browser or type the transcript."
          : "Allow microphone access and try again, or type the transcript.",
      );
    }
  }

  return {
    phase,
    busy: phase !== "idle",
    elapsed,
    text,
    preview,
    error,
    setText(value: string) {
      if (!active.current) {
        setText(value);
        setError("");
      }
    },
    start,
    stop: () => active.current?.stop(),
    cancel: () => active.current?.cancel(),
  };
}
