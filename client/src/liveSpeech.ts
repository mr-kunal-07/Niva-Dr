// Browsers expose either the standard constructor or the older webkit name.
// The DOM library currently types the results, but not the recognizer itself.
type SpeechEngine = {
  lang: string;
  interimResults: boolean;
  continuous: boolean;
  processLocally?: boolean;
  quality?: string;
  onstart: (() => void) | null;
  onaudiostart?: (() => void) | null;
  onaudioend?: (() => void) | null;
  onresult: ((event: { results: SpeechRecognitionResultList }) => void) | null;
  onerror: ((event: { error: string }) => void) | null;
  onend: (() => void) | null;
  start(track?: MediaStreamTrack): void;
  stop(): void;
  abort(): void;
};
type SpeechConstructor = {
  new (): SpeechEngine;
  install?(options: {
    langs: string[];
    processLocally: boolean;
    quality?: "dictation";
  }): Promise<boolean>;
  available?(options: {
    langs: string[];
    processLocally: boolean;
    quality?: "dictation";
  }): Promise<string>;
};
const browser = window as Window & {
  SpeechRecognition?: SpeechConstructor;
  webkitSpeechRecognition?: SpeechConstructor;
};
const Engine = browser.SpeechRecognition ?? browser.webkitSpeechRecognition;
export const supportsLiveSpeech = !!Engine;
export const speechLocale = (language: string) =>
  language === "en" ? "en-IN" : language === "hi" ? "hi-IN" : "";

// Do this while the form is open so starting the microphone needs no lookup.
// Do not download a language pack or ask for microphone permission here.
export type PackStatus =
  "available" | "downloadable" | "downloading" | "unavailable";
export async function localSpeechStatus(locale: string): Promise<PackStatus> {
  if (!locale || !Engine?.available) return "unavailable";
  try {
    const state = await Engine.available({
      langs: [locale],
      processLocally: true,
      quality: "dictation",
    });
    if (state === "available") return state;
    if (Engine.install && (state === "downloadable" || state === "downloading"))
      return state;
  } catch {
    /* Optional browser capability. */
  }
  return "unavailable";
}

export async function installLocalSpeech(locale: string) {
  if (!locale || !Engine?.install) return false;
  try {
    return (
      (await Engine.install({
        langs: [locale],
        processLocally: true,
        quality: "dictation",
      })) && (await localSpeechStatus(locale)) === "available"
    );
  } catch {
    return false;
  }
}

export function openVoiceMicrophone() {
  return navigator.mediaDevices.getUserMedia({
    audio: {
      channelCount: 1,
      noiseSuppression: true,
      echoCancellation: true,
      autoGainControl: true,
    },
  });
}

// start(track) silently ignores its argument in unsupported engines, which
// would open a second microphone. Only use it on supported desktop builds.
function supportsAudioTrack() {
  const ua = navigator.userAgent;
  if (!navigator.mediaDevices?.getUserMedia || /Android|iPhone|iPad/.test(ua))
    return false;
  const chrome = ua.match(/Chrome\/(\d+)/);
  return !!chrome && Number(chrome[1]) >= 135;
}

export function startLiveSpeech(
  locale: string,
  local: boolean,
  signal: AbortSignal,
  events: {
    listening: (stream?: MediaStream) => void;
    preview: (text: string) => void;
    finishing: () => void;
    complete: (text: string) => void;
    error: (message: string, useClinic: boolean, listened: boolean) => void;
  },
) {
  if (!Engine || !locale) throw new Error("Live speech unavailable");
  const recognition = new Engine();
  recognition.lang = locale;
  recognition.interimResults = true;
  // One utterance per tap. Some engines leave short phrases as interim
  // forever in continuous mode. A natural pause can now finish the field.
  recognition.continuous = false;
  if (local) {
    if (!("processLocally" in recognition))
      throw new Error("Offline speech unavailable");
    recognition.processLocally = true;
    if ("quality" in recognition) recognition.quality = "dictation";
  }

  let done = false;
  let stopping = false;
  let listening = false;
  let finalText = "";
  let pending = false;
  let timer: number;
  let microphone: MediaStream | undefined;
  function release() {
    microphone?.getTracks().forEach((track) => track.stop());
    microphone = undefined;
  }
  function close(abort: boolean) {
    done = true;
    clearTimeout(timer);
    signal.removeEventListener("abort", cancel);
    release();
    recognition.onaudiostart = null;
    recognition.onaudioend = null;
    recognition.onresult =
      recognition.onstart =
      recognition.onend =
      recognition.onerror =
        null;
    if (abort) {
      try {
        recognition.abort();
      } catch {
        /* Already ended. */
      }
    }
  }
  function cancel() {
    if (!done) close(true);
  }
  function fail(message: string, useClinic = false) {
    if (done) return;
    close(true);
    events.error(message, useClinic, listening);
  }
  function finish(timedOut = false) {
    if (done) return;
    // Never turn tentative words or an unfinished dosage into a saved note.
    if (pending || !finalText) {
      fail(
        pending || timedOut
          ? "Live speech did not finish."
          : "Live speech returned no text.",
        true,
      );
      return;
    }
    close(timedOut);
    events.complete(finalText);
  }
  function finishing() {
    stopping = true;
    clearTimeout(timer);
    events.finishing();
    timer = window.setTimeout(() => finish(true), 4000);
  }
  function stop() {
    if (stopping || done) return;
    finishing();
    try {
      recognition.stop();
      release();
    } catch {
      fail("Live speech stopped.", true);
    }
  }
  // Starting the service can precede actual microphone capture by seconds.
  const waitForAudio = "onaudiostart" in recognition;
  function ready() {
    if (done || stopping || listening) return;
    listening = true;
    clearTimeout(timer);
    timer = window.setTimeout(stop, 30000);
    events.listening(microphone);
  }
  recognition.onaudiostart = ready;
  recognition.onaudioend = () => {
    if (done || stopping) return;
    finishing();
    release();
  };
  recognition.onstart = () => {
    if (!waitForAudio) ready();
  };
  recognition.onresult = ({ results }) => {
    if (done) return;
    ready();
    // Each event contains the complete list. Interim guesses can be revised
    // or removed, so reconstruct it instead of appending the latest event.
    const parts = Array.from(results, (r) => ({
      final: r.isFinal,
      text: r[0]?.transcript.trim() || "",
    })).filter((r) => r.text);
    finalText = parts
      .filter((r) => r.final)
      .map((r) => r.text)
      .join(" ");
    pending = parts.some((r) => !r.final);
    events.preview(parts.map((r) => r.text).join(" "));
  };
  recognition.onerror = ({ error }) => {
    if (error === "not-allowed" || error === "audio-capture") {
      fail("Check microphone access in your browser, then try again.");
    } else if (error === "no-speech") {
      fail("No speech heard. Check the microphone and try again.");
    } else {
      const reason =
        error === "network"
          ? "The browser lost its speech connection."
          : error === "service-not-allowed"
            ? "This browser blocked its speech service."
            : error === "language-not-supported"
              ? "The speech service cannot use this language."
              : "The browser stopped recognizing speech.";
      fail(reason, true);
    }
  };
  recognition.onend = () => finish();
  signal.addEventListener("abort", cancel, { once: true });
  timer = window.setTimeout(
    () => fail("Live speech could not start.", true),
    10000,
  );
  if (supportsAudioTrack()) {
    openVoiceMicrophone().then(
      (stream) => {
        microphone = stream;
        if (done) {
          release();
          return;
        }
        try {
          recognition.start(stream.getAudioTracks()[0]);
        } catch {
          fail("Live speech could not start.", true);
        }
      },
      () => fail("Check microphone access in your browser, then try again."),
    );
  } else {
    try {
      recognition.start();
    } catch (error) {
      cancel();
      throw error;
    }
  }
  return stop;
}
