import { expect, test, type Page } from "@playwright/test";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { createServer } from "node:http";

// Chromium fetches worklet modules outside page.route. Serve that single
// public script over loopback so preview tests really exercise streaming.
const loopback = createServer((req, res) => {
  if (req.url !== "/tinyasr/microphone.js") {
    res.writeHead(404).end();
    return;
  }
  res.setHeader("Content-Type", "text/javascript");
  res.end(readFileSync(resolve("dist/tinyasr/microphone.js")));
});
let origin: string;
test.beforeAll(async () => {
  await new Promise<void>((done) => loopback.listen(0, "127.0.0.1", done));
  const address = loopback.address();
  if (!address || typeof address === "string")
    throw Error("Test server failed to start");
  origin = "http://127.0.0.1:" + address.port;
});
test.afterAll(() => {
  loopback.close();
});

// Run against a local production build with synthetic data and no real microphone.
test.use({
  launchOptions: {
    executablePath: process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH,
    args: [
      "--use-fake-device-for-media-stream",
      "--use-fake-ui-for-media-stream",
    ],
  },
});
async function visit(page: Page, scenario = "ok") {
  const uploads: string[] = [],
    drafts: string[] = [];
  if (scenario !== "real" && scenario !== "corrupt" && scenario !== "baseline")
    await page.addInitScript((kind) => {
      const w = window as any;
      class StubWorker {
        onmessage?: (ev: any) => void;
        frames = 0;
        constructor() {
          if (kind === "unavailable") throw Error("No Worker");
        }
        postMessage({ type, id, language, samples }: any) {
          const emit = (type: string, text?: string) =>
            queueMicrotask(() =>
              this.onmessage?.({ data: { type, id, text } }),
            );
          if (type === "load") {
            w.loadedLanguage = language;
            w.readyTest = () => emit("ready");
            if (kind !== "slow") w.readyTest();
          } else if (type === "audio" && samples.length > 0) {
            this.frames++;
            emit("preview", "provisional words");
          } else if (type === "finish") {
            w.finishTest = () =>
              emit(
                kind === "fail" ? "error" : "result",
                this.frames && kind !== "empty" ? "confirmed words" : "",
              );
            if (kind !== "late") w.finishTest();
          }
        }
        terminate() {}
      }
      w.Worker = StubWorker;
    }, scenario);
  const patient = {
    id: "sample",
    number: 1001,
    name: "Test User",
    phone: "9000000000",
    dob: "1990-01-01",
    gender: "Unspecified",
    visitCount: 0,
    email: "",
    address: "",
    bloodGroup: "",
    createdAt: new Date().toISOString(),
  };
  await page.route("**/*", (route) => {
    const request = route.request(),
      url = new URL(request.url()),
      path = url.pathname;
    if (url.origin !== origin) return route.abort();
    if (path === "/patients/sample")
      return route.fulfill({
        path: resolve("dist/index.html"),
        headers: {
          "Content-Security-Policy":
            "default-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:",
        },
      });
    if (path.startsWith("/assets/tinyWorker-"))
      return route.fulfill({
        path: resolve("dist" + path),
        headers: {
          "Content-Security-Policy":
            "default-src 'none'; connect-src 'self'; script-src 'self' 'wasm-unsafe-eval'",
        },
      });
    if (/^\/tinyasr\/[\w.-]+$/.test(path)) {
      if (scenario === "baseline" && path.endsWith("-relaxed.wasm"))
        return route.fulfill({ body: "invalid binary" });
      if (scenario === "corrupt" && path.endsWith(".gz"))
        return route.fulfill({ body: "invalid" });
      return route.fulfill({
        path: resolve("dist" + path),
        contentType: path.endsWith(".js")
          ? "text/javascript"
          : "application/octet-stream",
      });
    }
    if (/^\/assets\/[\w.-]+$/.test(path))
      return route.fulfill({ path: resolve("dist" + path) });
    if (path === "/api/session")
      return route.fulfill({ json: { user: { email: "test@example.test" } } });
    if (path === "/api/patients/sample")
      return route.fulfill({ json: { patient, visits: [] } });
    if (path.endsWith("/draft")) {
      if (request.method() !== "GET") drafts.push(request.postData() || "");
      return route.fulfill({
        json: { version: request.method() === "GET" ? 0 : drafts.length },
      });
    }
    if (path === "/api/transcribe") {
      uploads.push(url.search);
      return route.fulfill({ json: { text: "From clinic" } });
    }
    if (path.startsWith("/api/"))
      return route.fulfill({
        json: {
          clinicName: "Demo",
          channels: { sms: false, whatsapp: false },
          reminders: [],
          templates: [],
          suggestions: [],
        },
      });
    return route.abort();
  });
  await page.goto(origin + "/patients/sample");
  await page.getByRole("button", { name: "Record visit", exact: true }).click();
  const mic = page.getByRole("button", { name: "Dictate Clinical notes" });
  const mode = page.getByLabel("Dictation mode");
  const notes = page.getByLabel("Clinical notes", { exact: true });
  const language = page.getByLabel("Speech language");
  const stop = page.getByRole("button", { name: /Stop recording/ });
  return { uploads, drafts, mode, notes, language, mic, stop };
}

// Exercise the production worker in Chromium with the same script policy as Go.
test("TinyASR loads both verified models with no provider or clinic call", async ({
  page,
}) => {
  test.setTimeout(90000);
  const { mode, language, uploads, mic, stop, notes } = await visit(
    page,
    "real",
  );
  await expect(mode).toHaveValue("tiny");
  const ready = page.getByText(/TinyASR runs on this device/);
  await expect(ready).toBeVisible({ timeout: 35000 });
  await language.selectOption("hi");
  await expect
    .poll(() =>
      page.evaluate(() => performance.getEntriesByType("resource").length),
    )
    .toBeGreaterThan(0);
  await expect(ready).toBeVisible({ timeout: 35000 });
  await page.evaluate(() => {
    navigator.mediaDevices.getUserMedia = async () => {
      const ctx = new AudioContext();
      const dest = ctx.createMediaStreamDestination(),
        source = ctx.createConstantSource();
      source.offset.value = 0;
      source.connect(dest);
      source.start();
      await ctx.resume();
      (window as any).silentContext = ctx;
      return dest.stream;
    };
  });
  await notes.fill("Existing entry");
  await mic.click();
  await expect(stop).toBeVisible();
  await page.waitForTimeout(1100);
  await stop.click();
  await expect(
    page.getByRole("button", { name: "Use Clinic", exact: true }),
  ).toBeVisible({ timeout: 15000 });
  await expect(notes).toHaveValue("Existing entry");
  await page.evaluate(() => (window as any).silentContext.close());
  expect(uploads).toEqual([]);
});

test("The standard engine still loads when the optimized binary fails validation", async ({
  page,
}) => {
  test.setTimeout(45000);
  const { uploads } = await visit(page, "baseline");
  await expect(page.getByText(/TinyASR runs on this device/)).toBeVisible({
    timeout: 35000,
  });
  expect(uploads).toEqual([]);
});

const indianDirectory = process.env.NIVA_EN_IN_PCM_DIR;
test("Indian English travels through the real microphone worklet and TinyASR worker", async ({
  page,
}) => {
  test.skip(
    !indianDirectory,
    "Provide local en-IN benchmark PCM to run speech evaluation",
  );
  test.setTimeout(190000);
  const { notes, mic, stop, uploads, drafts } = await visit(page, "real");
  await expect(page.getByText(/TinyASR runs on this device/)).toBeVisible({
    timeout: 30000,
  });
  for (const file of ["in002.pcm", "in010.pcm"]) {
    const pcm = readFileSync(resolve(indianDirectory!, file));
    await page.evaluate((base64) => {
      const bytes = Uint8Array.from(atob(base64), (c) => c.charCodeAt(0));
      navigator.mediaDevices.getUserMedia = async () => {
        const ctx = new AudioContext({ sampleRate: 48000 });
        const dst = ctx.createMediaStreamDestination(),
          src = ctx.createBufferSource();
        src.buffer = ctx.createBuffer(1, bytes.length / 2, 16000);
        src.buffer.copyToChannel(
          Float32Array.from(new Int16Array(bytes.buffer), (v) => v / 32768),
          0,
        );
        src.connect(dst);
        await ctx.resume();
        (window as any).playTest = () =>
          new Promise<void>((done) => {
            src.onended = () => done();
            src.start(ctx.currentTime + 0.2);
          });
        (window as any).closeTest = () => ctx.close();
        return dst.stream;
      };
    }, pcm.toString("base64"));
    await notes.fill("Prior");
    await mic.click();
    await expect(stop).toBeVisible();
    await page.evaluate(() => (window as any).playTest());
    await expect(notes).toHaveValue("Prior");
    const ended = Date.now();
    await stop.click();
    await expect(mic).toBeEnabled({ timeout: 25000 });
    const text = await notes.inputValue();
    console.log(file, "after Stop", Date.now() - ended, "ms", text);
    expect(text).toMatch(
      file === "in002.pcm"
        ? /^Prior I feel more positive and refreshed/i
        : /^Prior I.*fine.*what about you/i,
    );
    await page.evaluate(() => (window as any).closeTest());
  }
  expect(uploads).toEqual([]);
  expect(drafts.join("")).not.toContain("base64");
});

for (const width of [320, 1360]) {
  test(
    "Only confirmed words append once and the field stays editable at " + width,
    async ({ page }) => {
      await page.setViewportSize({ width, height: 800 });
      const { mic, stop, mode, notes, language, uploads, drafts } =
        await visit(page);
      await expect(mode).toHaveValue("tiny");
      await expect(language).toHaveValue("en");
      await expect(page.getByText(/TinyASR runs on this device/)).toBeVisible();
      expect(
        await page
          .getByRole("dialog")
          .evaluate((e) => e.scrollWidth - e.clientWidth),
      ).toBeLessThanOrEqual(1);
      await mic.click();
      await expect(stop).toBeVisible();
      await expect(language).toBeDisabled();
      await expect(
        page.getByRole("button", { name: "Save visit" }),
      ).toBeDisabled();
      await expect(page.getByText("provisional words")).toBeVisible();
      await notes.fill("Typed");
      await page.waitForTimeout(650);
      expect(drafts.join("")).not.toContain("provisional words");
      await stop.click();
      await expect(notes).toHaveValue("Typed confirmed words");
      await language.selectOption("hi");
      await expect
        .poll(() => page.evaluate(() => (window as any).loadedLanguage))
        .toBe("hi");
      await mic.click();
      await expect(stop).toBeVisible();
      await expect(page.getByText("provisional words")).toBeVisible();
      await stop.click();
      await expect(notes).toHaveValue("Typed confirmed words confirmed words");
      expect(uploads).toEqual([]);
    },
  );
}

for (const modeName of ["empty", "fail", "unavailable", "corrupt"]) {
  test(
    modeName + " local result can only be sent to Whisper by explicit action",
    async ({ page }) => {
      const { mic, stop, notes, uploads, language } = await visit(
        page,
        modeName,
      );
      await notes.fill("Original");
      await mic.click();
      await expect(stop).toBeVisible();
      await page.waitForTimeout(700);
      await stop.click();
      const recover = page.getByRole("button", {
        name: "Use Clinic",
        exact: true,
      });
      await expect(recover).toBeVisible({ timeout: 20000 });
      expect(uploads).toEqual([]);
      await expect(notes).toHaveValue("Original");
      await expect(
        page.getByRole("button", { name: "Save visit" }),
      ).toBeDisabled();
      await language.selectOption("hi");
      await recover.click();
      await expect(notes).toHaveValue("Original From clinic");
      expect(uploads).toEqual(["?language=en"]);
    },
  );
}

test("Recovery expiry and discard clear audio without uploading", async ({
  page,
}) => {
  await page.clock.install();
  const { mic, stop, notes, uploads } = await visit(page, "empty");
  await notes.fill("Original");
  for (const discard of [true, false]) {
    await mic.click();
    await expect(stop).toBeVisible();
    await page.waitForTimeout(650);
    await stop.click();
    const recover = page.getByRole("button", {
      name: "Use Clinic",
      exact: true,
    });
    await expect(recover).toBeVisible();
    if (discard)
      await page.getByRole("button", { name: "Discard", exact: true }).click();
    else await page.clock.fastForward(61000);
    await expect(recover).toHaveCount(0);
    await expect(mic).toBeEnabled();
  }
  await expect(page.getByText(/discarded after one minute/)).toBeVisible();
  await expect(notes).toHaveValue("Original");
  expect(uploads).toEqual([]);
});
test("Permission rejection and cancelling a late result leave notes unchanged", async ({
  page,
}) => {
  const { mic, stop, notes, uploads } = await visit(page, "late");
  await page.evaluate(() => {
    const media = navigator.mediaDevices,
      original = media.getUserMedia.bind(media);
    media.getUserMedia = async (...args) => {
      media.getUserMedia = original;
      throw new DOMException("no", "NotAllowedError");
    };
  });
  await notes.fill("Typed");
  await mic.click();
  await expect(page.getByText(/Check microphone access/)).toBeVisible();
  await mic.click();
  await expect(stop).toBeVisible();
  await page.waitForTimeout(600);
  await stop.click();
  await page.getByRole("button", { name: /Discard dictation/ }).click();
  await page.evaluate(() => (window as any).finishTest());
  await expect(mic).toBeEnabled();
  await expect(notes).toHaveValue("Typed");
  expect(uploads).toEqual([]);
});

test("Auto and the remembered Clinic preference use the existing Whisper queue", async ({
  page,
}) => {
  const { mode, language, notes, mic, stop, uploads } = await visit(page);
  await language.selectOption("auto");
  await expect(mode).toHaveValue("clinic");
  await expect(mode).toBeDisabled();
  await mic.click();
  await expect(stop).toBeVisible();
  await page.waitForTimeout(730);
  await stop.click();
  await expect(notes).toHaveValue("From clinic");
  expect(uploads).toEqual(["?language=auto"]);
  await language.selectOption("en");
  await expect(mode).toHaveValue("tiny");
  await mode.selectOption("clinic");
  await page.reload();
  await page.getByRole("button", { name: "Record visit", exact: true }).click();
  await expect(mode).toHaveValue("clinic");
});

test("Recording during the model download preserves the beginning", async ({
  page,
}) => {
  const { mic, stop, notes, uploads } = await visit(page, "slow");
  await expect(page.getByText(/Loading TinyASR/)).toBeVisible();
  await mic.click();
  await expect(stop).toBeVisible();
  await page.waitForTimeout(730);
  await stop.click();
  await expect(page.getByText("Finishing…")).toBeVisible();
  await page.evaluate(() => (window as any).readyTest());
  await expect(notes).toHaveValue("confirmed words");
  expect(uploads).toEqual([]);
});
