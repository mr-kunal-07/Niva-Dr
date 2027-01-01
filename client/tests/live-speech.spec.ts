import { expect, test, type Page } from "@playwright/test";
import { resolve } from "node:path";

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
async function visit(page: Page, available = true) {
  const uploads: string[] = [],
    drafts: string[] = [];
  await page.addInitScript((available) => {
    const testWindow = window as any;
    class MockSpeech {
      static async available() {
        return "available";
      }
      processLocally = false;
      onaudiostart: (() => void) | null = null;
      start() {
        testWindow.speech = this;
        (this as any).onstart();
        if (!testWindow.deferAudio) this.onaudiostart?.();
      }
      stop() {}
      abort() {
        testWindow.aborted = true;
      }
    }
    Object.defineProperty(window, "SpeechRecognition", {
      value: available ? MockSpeech : undefined,
    });
    Object.defineProperty(window, "webkitSpeechRecognition", {
      value: undefined,
    });
  }, available);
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
    if (url.hostname !== "voice.test") return route.abort();
    if (path === "/patients/sample")
      return route.fulfill({ path: resolve("dist/index.html") });
    if (/^\/assets\/[\w.-]+$/.test(path))
      return route.fulfill({ path: resolve("dist" + path) });
    if (path === "/api/session")
      return route.fulfill({ json: { user: { email: "test@example.test" } } });
    if (path === "/api/patients/sample")
      return route.fulfill({ json: { patient, visits: [] } });
    if (path.endsWith("/draft")) {
      if (request.method() !== "GET") drafts.push(request.postData() || "");
      return route.fulfill({ json: { version: drafts.length } });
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
  await page.goto("https://voice.test/patients/sample");
  await page.getByRole("button", { name: "Record visit", exact: true }).click();
  const mic = page.getByRole("button", { name: "Dictate Clinical notes" });
  const mode = page.getByLabel("Dictation mode");
  const notes = page.getByLabel("Clinical notes", { exact: true });
  const language = page.getByLabel("Speech language");
  const stop = page.getByRole("button", { name: /Stop recording/ });
  return { uploads, drafts, mode, notes, language, mic, stop };
}

for (const width of [320, 1360]) {
  test(
    "Live dictation applies confirmed words once at width " + width,
    async ({ page }) => {
      await page.setViewportSize({ width, height: 800 });
      const { mode, mic, stop, language, notes, uploads, drafts } =
        await visit(page);
      await expect(mode).toHaveValue("live");
      await expect(language).toHaveValue("en");
      await expect(page.getByText(/may send audio/)).toBeVisible();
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
      expect(
        await page.evaluate(() => {
          const s = (window as any).speech;
          s.onresult({
            results: [{ isFinal: false, 0: { transcript: "wrong words" } }],
          });
          return [s.lang, s.interimResults, s.processLocally, s.continuous];
        }),
      ).toEqual(["en-IN", true, true, false]);
      await expect(page.getByText("wrong words")).toBeVisible();
      await expect(notes).toHaveValue("");
      await notes.fill("Typed");
      await page.waitForTimeout(600);
      expect(drafts.join("")).not.toContain("wrong words");
      await stop.click();
      await page.evaluate(() => {
        const s = (window as any).speech;
        const first = { isFinal: true, 0: { transcript: "first" } };
        s.onresult({ results: [first] });
        s.onresult({
          results: [first, { isFinal: true, 0: { transcript: "second" } }],
        });
        s.onend();
      });
      await expect(notes).toHaveValue("Typed first second");
      await expect(mode).toBeEnabled();
      await language.selectOption("hi");
      await mic.click();
      await expect(stop).toBeVisible();
      expect(await page.evaluate(() => (window as any).speech.lang)).toBe(
        "hi-IN",
      );
      await stop.click();
      await page.getByRole("button", { name: /Discard dictation/ }).click();
      expect(await page.evaluate(() => (window as any).aborted)).toBe(true);
      await expect(notes).toHaveValue("Typed first second");
      await language.selectOption("auto");
      await expect(mode).toHaveValue("clinic");
      await expect(mode).toBeDisabled();
      expect(uploads).toEqual([]);
    },
  );
}

test("A failed session never uploads or saves a partial. Clinic retry captures a fresh clip", async ({
  page,
}) => {
  const { mic, stop, notes, mode, uploads } = await visit(page);
  await mic.click();
  await expect(stop).toBeVisible();
  await page.evaluate(() => {
    const s = (window as any).speech;
    s.onresult({
      results: [{ isFinal: false, 0: { transcript: "unconfirmed" } }],
    });
    s.onerror({ error: "network" });
  });
  await expect(mode).toHaveValue("clinic");
  await expect(notes).toHaveValue("");
  expect(uploads).toEqual([]);
  await mic.click();
  await expect(stop).toBeVisible();
  await page.waitForTimeout(750);
  await stop.click();
  await expect(notes).toHaveValue("From clinic");
  expect(uploads).toEqual(["?language=en"]);
});

test("Unsupported browsers keep Clinic mode", async ({ page }) => {
  const { mode } = await visit(page, false);
  await expect(mode).toHaveValue("clinic");
  await expect(mode).toBeDisabled();
});

test("Silence, permission errors and unconfirmed endings keep existing text", async ({
  page,
}) => {
  const { mic, mode, notes, uploads, stop } = await visit(page);
  await notes.fill("Original");
  for (const error of ["no-speech", "not-allowed"]) {
    await mic.click();
    await expect(stop).toBeVisible();
    await page.evaluate(
      (error) => (window as any).speech.onerror({ error }),
      error,
    );
    await expect(mode).toHaveValue("live");
    await expect(notes).toHaveValue("Original");
  }
  await mic.click();
  await expect(stop).toBeVisible();
  await page.evaluate(() => {
    const s = (window as any).speech;
    s.onresult({
      results: [
        { isFinal: true, 0: { transcript: "partial sentence" } },
        { isFinal: false, 0: { transcript: "still speaking" } },
      ],
    });
    s.onend();
  });
  await expect(mode).toHaveValue("clinic");
  await expect(notes).toHaveValue("Original");
  expect(uploads).toEqual([]);
});

test("Wait for audio capture and ignore late events after cancellation", async ({
  page,
}) => {
  const { mic, stop, notes } = await visit(page);
  await page.evaluate(() => {
    (window as any).deferAudio = true;
  });
  await mic.click();
  await expect(page.getByText(/Waiting for microphone/)).toBeVisible();
  await expect(stop).toHaveCount(0);
  await expect
    .poll(() => page.evaluate(() => !!(window as any).speech))
    .toBe(true);
  await page.evaluate(() => {
    const w = window as any;
    w.late = w.speech.onresult;
    w.speech.onaudiostart();
  });
  await expect(stop).toBeVisible();
  await stop.click();
  await page.getByRole("button", { name: /Discard dictation/ }).click();
  await page.evaluate(() => {
    (window as any).late({
      results: [{ isFinal: true, 0: { transcript: "discarded" } }],
    });
  });
  await expect(notes).toHaveValue("");
  await expect(mic).toBeEnabled();
});

test("A pause can end the utterance without a second tap", async ({ page }) => {
  const { mic, stop, notes, uploads } = await visit(page);
  await mic.click();
  await expect(stop).toBeVisible();
  await page.evaluate(() => {
    const s = (window as any).speech;
    s.onaudioend();
    s.onresult({
      results: [{ isFinal: true, 0: { transcript: "after a pause" } }],
    });
    s.onend();
  });
  await expect(notes).toHaveValue("after a pause");
  await expect(mic).toBeEnabled();
  expect(uploads).toEqual([]);
});
