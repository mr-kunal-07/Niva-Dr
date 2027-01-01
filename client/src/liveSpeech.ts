// Local recognition is isolated from the form. One worker per visit/language,
// one active microphone. The server is only used through VisitMic's Clinic path.
export type ModelState = "loading" | "ready" | "failed";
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

export class TinySpeech {
  private worker?: Worker;
  private timer?: number;
  private id = 0;
  private state: ModelState = "loading";
  private preview?: (text: string) => void;
  private committed?: (text: string) => void;
  private queuedSamples = 0;
  private pending: Float32Array[] = [];
  private resolve?: (text: string) => void;
  private finishing = false;

  constructor(
    language: string,
    private notify: (state: ModelState) => void,
  ) {
    try {
      const w = (this.worker = new Worker(
        new URL("./tinyWorker.ts", import.meta.url),
        { type: "module" },
      ));
      w.onerror = w.onmessageerror = () => this.fail();
      w.onmessage = ({ data }) => {
        if (this.worker !== w) return;
        if (data.type === "error") {
          this.fail();
          return;
        }
        if (data.type === "ready") {
          clearTimeout(this.timer);
          this.notify((this.state = "ready"));
          if (this.resolve) {
            this.start();
            for (const frame of this.pending) this.send(frame);
            this.pending = [];
            if (this.finishing) this.finish();
          }
          return;
        }
        if (data.id !== this.id || !this.resolve) return;
        if (data.type === "processed") this.queuedSamples -= data.count;
        if (data.type === "committed") this.committed?.(data.text);
        if (data.type === "preview") this.preview?.(data.text);
        if (data.type === "result") this.complete(data.text);
      };
      this.timer = window.setTimeout(() => this.fail(), 125000);
      w.postMessage({ type: "load", language });
    } catch {
      this.fail();
    }
  }
  private start() {
    this.worker?.postMessage({
      type: "start",
      id: this.id,
      conversation: !!this.committed,
    });
  }
  begin(
    signal: AbortSignal,
    show: (text: string) => void,
    committed?: (text: string) => void,
  ) {
    if (this.resolve) throw Error("Speech already in use");
    const id = ++this.id;
    if (!this.worker || signal.aborted) return Promise.resolve("");
    this.preview = show;
    this.committed = committed;
    this.finishing = false;
    const result = new Promise<string>((resolve) => {
      this.resolve = resolve;
    });
    signal.addEventListener(
      "abort",
      () => {
        if (id === this.id && this.resolve) {
          if (this.state === "ready")
            this.worker?.postMessage({ type: "cancel", id });
          this.complete("");
        }
      },
      { once: true },
    );
    if (this.state === "ready") this.start();
    return result;
  }
  push(samples: Float32Array) {
    if (!this.resolve) return;
    if (this.committed) this.queuedSamples += samples.length;
    if (this.state === "loading") this.pending.push(samples);
    else this.send(samples);
  }
  private send(samples: Float32Array) {
    this.worker?.postMessage({ type: "audio", id: this.id, samples }, [
      samples.buffer as ArrayBuffer,
    ]);
  }
  // Bound the copy waiting for a model download or a slow decoder to ~3.8 MB.
  get behind() {
    return this.queuedSamples >= 60 * 16000;
  }
  finish() {
    if (!this.resolve) return;
    this.finishing = true;
    clearTimeout(this.timer);
    if (this.state === "ready")
      this.worker?.postMessage({ type: "finish", id: this.id });
    this.timer = window.setTimeout(
      () => this.fail(),
      this.committed ? 60000 : this.state === "loading" ? 30000 : 18000,
    );
  }
  private complete(text: string) {
    if (this.state !== "loading") clearTimeout(this.timer);
    this.resolve?.(text);
    this.resolve = this.preview = this.committed = undefined;
    this.queuedSamples = 0;
    this.pending = [];
  }
  private fail() {
    this.dispose();
    this.notify((this.state = "failed"));
  }
  dispose() {
    clearTimeout(this.timer);
    this.worker?.terminate();
    this.worker = undefined;
    this.complete("");
  }
}

// The worklet supplies 100 ms frames at 16 kHz. No recording is retained
// here. Both modes flush a final short frame before asking TinyASR to finish.
export async function captureFrames(
  stream: MediaStream,
  signal: AbortSignal,
  seconds: number,
  push: (frame: Float32Array) => void,
) {
  const ctx = new AudioContext({ sampleRate: 16000 });
  let timer: number, flush: number, watchdog: number;
  let node: AudioWorkletNode | undefined;
  let resolve: (warning: string) => void;
  const ended = new Promise<string>((done) => {
    resolve = done;
  });
  let ready: () => void;
  const firstFrame = new Promise<void>((done) => {
    ready = done;
  });
  const limit = 16000 * seconds;
  const interruption =
    "Audio was interrupted. Check the transcript before continuing.";
  let warning = "";
  let size = 0,
    closed = false,
    stopping = false;
  const release = () => stream.getTracks().forEach((t) => t.stop());
  const end = () => {
    if (closed) return;
    closed = true;
    clearTimeout(timer);
    clearTimeout(flush);
    clearTimeout(watchdog);
    signal.removeEventListener("abort", end);
    for (const track of stream.getAudioTracks()) {
      track.onended = track.onmute = null;
    }
    release();
    node?.disconnect();
    node?.port.close();
    void ctx.close().catch(() => {});
    ready();
    resolve(warning);
  };
  const stop = () => {
    if (stopping || closed) return;
    stopping = true;
    node?.port.postMessage("flush");
    // A background tab can suspend its worklet or throttle its timers.
    // Release the device immediately while the last buffered frame drains.
    release();
    flush = window.setTimeout(() => {
      warning = interruption;
      end();
    }, 500);
  };
  const interrupt = () => {
    warning = interruption;
    stop();
  };
  signal.addEventListener("abort", end, { once: true });
  try {
    if (ctx.sampleRate !== 16000 || !ctx.audioWorklet)
      throw Error("Unsupported capture");
    await Promise.all([
      ctx.resume(),
      ctx.audioWorklet.addModule("/tinyasr/microphone.js"),
    ]);
    if (signal.aborted) throw Error("Cancelled");
    const input = ctx.createMediaStreamSource(stream);
    node = new AudioWorkletNode(ctx, "niva-visit", {
      channelCount: 1,
      channelCountMode: "explicit",
    });
    node.onprocessorerror = interrupt;
    const checkFrames = () => {
      clearTimeout(watchdog);
      watchdog = window.setTimeout(interrupt, 5000);
    };
    node.port.onmessage = ({ data }: { data: Float32Array | null }) => {
      if (closed) return;
      if (!data) {
        end();
        return;
      }
      checkFrames();
      const part = data.subarray(0, limit - size);
      if (!size && part.length) ready();
      size += part.length;
      if (part.length) push(part);
      if (size === limit) end();
    };
    input.connect(node).connect(ctx.destination);
    const track = stream.getAudioTracks()[0];
    track.onended = interrupt;
    track.onmute = interrupt;
    if (track.readyState === "ended") interrupt();
    timer = window.setTimeout(stop, seconds * 1000);
    checkFrames();
    // Opening the graph can precede the first audio by several hundred ms.
    // Don't invite someone to speak until the worklet is receiving samples.
    await firstFrame;
    return { stream, stop, ended };
  } catch (err) {
    signal.removeEventListener("abort", end);
    if (!closed) void ctx.close().catch(() => {});
    throw err;
  }
}

// Only short, per-field dictation retains a clip for explicit Whisper retry.
export async function streamClip(
  stream: MediaStream,
  signal: AbortSignal,
  engine: TinySpeech,
) {
  const copy = new Int16Array(16000 * 30);
  let size = 0;
  const { stop, ended } = await captureFrames(stream, signal, 30, (part) => {
    for (const n of part)
      copy[size++] = Math.round(Math.max(-1, Math.min(1, n)) * 32767);
    engine.push(part);
  });
  const clip = ended.then(() =>
    signal.aborted || !size ? null : copy.subarray(0, size),
  );
  return { stream, stop, clip };
}
