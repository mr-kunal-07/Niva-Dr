import assets from "./tinyAssets.json";

// A dedicated worker owns one language model and at most one recording.
// Only model assets cross the network. Audio and text stay in memory.
type Engine = { memory: WebAssembly.Memory } & Record<
  string,
  (...args: number[]) => number
>;
let api: Engine;
let model = 0,
  langPtr = 0,
  errorPtr = 0,
  session = 0,
  active = 0;
let committed: Word[] = [];
let conversation = false;
// Reject digital silence and a constant DC offset even if the decoder guesses
// words. Match Android's minimum of four active 20 ms frames above -60 dBFS.
let activeFrames = 0;
function measure(samples: Float32Array) {
  for (let i = 0; i + 320 <= samples.length && activeFrames < 4; i += 320) {
    let sum = 0,
      power = 0;
    for (let j = i; j < i + 320; j++) {
      sum += samples[j];
      power += samples[j] * samples[j];
    }
    if (power / 320 - (sum / 320) ** 2 >= 1 / (1024 * 1024)) activeFrames++;
  }
}
function sentence(words: Word[]) {
  return words
    .map((w, i) => {
      if (!i || w.join) return w.text;
      // Do not split common prescription abbreviations from what follows.
      const prior = words[i - 1].text;
      const lineBreak =
        conversation &&
        /[.!?।]$/.test(prior) &&
        !/(?:dr|tab|cap|inj|syp)\.$/i.test(prior);
      return (lineBreak ? "\n" : " ") + w.text;
    })
    .join("")
    .trim();
}
const decoder = new TextDecoder();

async function asset({ name, hash }: typeof assets.en) {
  const response = await fetch("/tinyasr/" + name + "?v=" + hash, {
    credentials: "omit",
    cache: "force-cache",
    signal: AbortSignal.timeout(120000),
  });
  if (!response.ok) throw Error("Missing model");
  const bytes = await response.arrayBuffer();
  const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", bytes));
  if (
    Array.from(digest, (b) => b.toString(16).padStart(2, "0")).join("") !== hash
  )
    throw Error("Invalid model");
  if (!name.endsWith(".gz")) return bytes;
  const gzip = new Blob([bytes])
    .stream()
    .pipeThrough(new DecompressionStream("gzip"));
  return new Response(gzip).arrayBuffer();
}
function put(bytes: Uint8Array) {
  const ptr = api.tinyasr_alloc(bytes.length);
  new Uint8Array(api.memory.buffer, ptr, bytes.length).set(bytes);
  return ptr;
}
function read(ptr: number) {
  if (!ptr) throw Error("No response");
  const bytes = new Uint8Array(api.memory.buffer);
  return decoder.decode(bytes.subarray(ptr, bytes.indexOf(0, ptr)));
}
// Prefer the upstream relaxed-SIMD kernels. Older browsers can still run
// the standard build. Both binaries have their own pinned digest.
async function engineBinary() {
  try {
    const fast = await asset(assets.fast);
    if (WebAssembly.validate(fast)) return fast;
  } catch {
    // Offline browsers may already have only the baseline binary cached.
  }
  return asset(assets.wasm);
}
async function load(language: "en" | "hi") {
  const [binary, weights, vad] = await Promise.all([
    engineBinary(),
    asset(assets[language]),
    asset(assets.vad),
  ]);
  const { instance } = await WebAssembly.instantiate(binary, {
    env: { now: () => performance.now() / 1000 },
  });
  api = instance.exports as unknown as Engine;
  errorPtr = api.tinyasr_alloc(512);
  langPtr = put(
    new TextEncoder().encode((language === "hi" ? "hi-Deva" : "en") + "\0"),
  );
  const w = put(new Uint8Array(weights)),
    v = put(new Uint8Array(vad));
  model = api.tinyasr_load(
    w,
    weights.byteLength,
    v,
    vad.byteLength,
    errorPtr,
    512,
  );
  api.tinyasr_dealloc(w, weights.byteLength);
  api.tinyasr_dealloc(v, vad.byteLength);
  if (!model) throw Error("Cannot load model");
}
type Word = { text: string; join?: boolean };
type EventWords = { type: string; words: Word[]; open: Word[]; tail: Word[] };
function events(ptr: number) {
  const list: EventWords[] = JSON.parse(read(ptr));
  let partial: Word[] | undefined;
  let changed = false;
  for (const e of list) {
    if (e.type === "commit" || e.type === "replace") {
      if (e.type === "replace") committed = [];
      committed.push(...e.words);
      changed = true;
      partial = [];
    } else if (e.type === "partial") partial = [...e.open, ...e.tail];
  }
  if (conversation && changed && activeFrames >= 4)
    postMessage({ type: "committed", id: active, text: sentence(committed) });
  if (partial && activeFrames >= 4)
    postMessage({
      type: "preview",
      id: active,
      text: sentence([...committed, ...partial]),
    });
}
function closeSession() {
  if (session) api.tinyasr_session_free(session);
  session = active = activeFrames = 0;
  conversation = false;
  committed = [];
}

self.onmessage = async ({ data }) => {
  const { type, id } = data;
  try {
    if (type === "load") {
      await load(data.language);
      postMessage({ type: "ready" });
    } else if (type === "start") {
      closeSession();
      session = api.tinyasr_session_new(
        model,
        langPtr,
        api.tinyasr_clock(),
        4,
        0,
        errorPtr,
        512,
      );
      if (!session) throw Error("Cannot start");
      active = id;
      conversation = !!data.conversation;
    } else if (session && id === active) {
      if (type === "audio") {
        const samples: Float32Array = data.samples;
        measure(samples);
        if (conversation)
          postMessage({ type: "processed", id, count: samples.length });
        if (!activeFrames) return;
        const p = put(
          new Uint8Array(
            samples.buffer,
            samples.byteOffset,
            samples.byteLength,
          ),
        );
        try {
          events(api.tinyasr_session_push(session, p, samples.length));
        } finally {
          api.tinyasr_dealloc(p, samples.byteLength);
        }
      } else if (type === "finish") {
        if (activeFrames >= 4) events(api.tinyasr_session_finish(session));
        // No unconfirmed partial words in visit fields or autosaved drafts.
        postMessage({
          type: "result",
          id,
          text: activeFrames >= 4 ? sentence(committed) : "",
        });
        closeSession();
      } else if (type === "cancel") closeSession();
    }
  } catch {
    // Do not send engine errors, audio or transcripts to diagnostics.
    postMessage({ type: "error", id });
  }
};
