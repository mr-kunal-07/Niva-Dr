import { test, type Page } from "@playwright/test";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { createServer } from "node:http";

export function setupSpeechTests() {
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
  return async function visit(page: Page, scenario = "ok") {
    const uploads: string[] = [],
      drafts: string[] = [];
    if (
      scenario !== "real" &&
      scenario !== "corrupt" &&
      scenario !== "baseline"
    )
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
              if (kind === "conversation" && this.frames === 1) {
                emit("committed", "stable words");
                w.failTest = () => emit("error");
              }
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
        return route.fulfill({
          json: { user: { email: "test@example.test" } },
        });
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
    await page
      .getByRole("button", { name: "Record visit", exact: true })
      .click();
    const mic = page.getByRole("button", { name: "Dictate Clinical notes" });
    const mode = page.getByLabel("Dictation mode");
    const notes = page.getByLabel("Clinical notes", { exact: true });
    const language = page.getByLabel("Speech language");
    const stop = page.getByRole("button", { name: /Stop recording/ });
    return { uploads, drafts, mode, notes, language, mic, stop };
  };
}
