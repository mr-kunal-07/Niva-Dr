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
            w.postMessage({ type: "start", id: this.id });
            for (const frame of this.pending) this.push(frame);
            this.pending = [];
            if (this.finishing) this.finish();
          }
          return;
        }
        if (data.id !== this.id || !this.resolve) return;
        if (data.type === "preview") this.preview?.(data.text);
        if (data.type === "result") this.complete(data.text);
      };
      this.timer = window.setTimeout(() => this.fail(), 125000);
      w.postMessage({ type: "load", language });
    } catch {
      this.fail();
    }
  }
  begin(signal: AbortSignal, show: (text: string) => void) {
    const id = ++this.id;
    if (!this.worker || signal.aborted) return Promise.resolve("");
    this.preview = show;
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
    if (this.state === "ready") this.worker.postMessage({ type: "start", id });
    return result;
  }
  push(samples: Float32Array) {
    if (!this.resolve) return;
    if (this.state === "loading") this.pending.push(samples);
    else
      this.worker?.postMessage({ type: "audio", id: this.id, samples }, [
        samples.buffer as ArrayBuffer,
      ]);
  }
  finish() {
    if (!this.resolve) return;
    this.finishing = true;
    clearTimeout(this.timer);
    if (this.state === "ready")
      this.worker?.postMessage({ type: "finish", id: this.id });
    this.timer = window.setTimeout(
      () => this.fail(),
      this.state === "loading" ? 30000 : 18000,
    );
  }
  private complete(text: string) {
    if (this.state !== "loading") clearTimeout(this.timer);
    this.resolve?.(text);
    this.resolve = this.preview = undefined;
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

// Retain one bounded copy of the same PCM in RAM for an explicit Whisper
// retry. The worker gets 100 ms at a time, even on 44.1/48 kHz microphones.
export async function streamClip(
  stream: MediaStream,
  signal: AbortSignal,
  engine: TinySpeech,
) {
  const ctx = new AudioContext({ sampleRate: 16000 });
  let timer: number, flush: number;
  let node: AudioWorkletNode | undefined;
  let resolve: (pcm: Int16Array | null) => void;
  const clip = new Promise<Int16Array | null>((done) => {
    resolve = done;
  });
  const copy = new Int16Array(16000 * 30);
  let size = 0,
    closed = false,
    stopping = false;
  const release = () => stream.getTracks().forEach((t) => t.stop());
  const end = () => {
    if (closed) return;
    closed = true;
    clearTimeout(timer);
    clearTimeout(flush);
    signal.removeEventListener("abort", end);
    release();
    node?.disconnect();
    node?.port.close();
    void ctx.close().catch(() => {});
    resolve(signal.aborted || !size ? null : copy.subarray(0, size));
  };
  const stop = () => {
    if (stopping || closed) return;
    stopping = true;
    node?.port.postMessage("flush");
    flush = window.setTimeout(end, 350);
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
    node.onprocessorerror = end;
    node.port.onmessage = ({ data }: { data: Float32Array | null }) => {
      if (closed) return;
      if (!data) {
        end();
        return;
      }
      const part = data.subarray(0, Math.min(data.length, copy.length - size));
      for (const n of part)
        copy[size++] = Math.round(Math.max(-1, Math.min(1, n)) * 32767);
      if (part.length) engine.push(part);
      if (size === copy.length) end();
    };
    input.connect(node).connect(ctx.destination);
    stream.getAudioTracks()[0].onended = stop;
    timer = window.setTimeout(stop, 30000);
    return { stream, stop, clip };
  } catch (err) {
    signal.removeEventListener("abort", end);
    if (!closed) void ctx.close().catch(() => {});
    throw err;
  }
}
