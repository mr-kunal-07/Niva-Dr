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
        return testWindow.localPack ?? "available";
      }
      static async install({ langs }: { langs: string[] }) {
        testWindow.installed = langs[0];
        if (testWindow.installFails) return false;
        testWindow.localPack = "available";
        return true;
      }
      processLocally = false;
      onaudiostart: (() => void) | null = null;
      start() {
        testWindow.speech = this;
        if (testWindow.startFailure) throw new Error("service error");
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
      await expect(page.getByText(/runs on this device/)).toBeVisible();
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

test("Network failure during speech keeps the same clip in memory until the user chooses Clinic", async ({
  page,
}) => {
  const { mic, stop, notes, mode, uploads, drafts, language } =
    await visit(page);
  await notes.fill("Keep");
  await mic.click();
  await expect(stop).toBeVisible();
  await page.evaluate(() => {
    const s = (window as any).speech;
    s.onresult({
      results: [{ isFinal: false, 0: { transcript: "unconfirmed" } }],
    });
    s.onerror({ error: "network" });
  });
  await expect(page.getByText(/Still recording/)).toBeVisible();
  await page.waitForTimeout(700);
  await stop.click();
  await expect(mode).toHaveValue("clinic");
  await expect(notes).toHaveValue("Keep");
  expect(drafts.join("")).not.toContain("unconfirmed");
  expect(uploads).toEqual([]);
  await language.selectOption("hi");
  await page.getByRole("button", { name: "Use Clinic", exact: true }).click();
  await expect(notes).toHaveValue("Keep From clinic");
  expect(uploads).toEqual(["?language=en"]);
  await language.selectOption("en");
  await expect(mode).toHaveValue("clinic");
  await page.reload();
  await page.getByRole("button", { name: "Record visit", exact: true }).click();
  await expect(mode).toHaveValue("clinic");
  await mode.selectOption("live");
  await expect(mode).toHaveValue("live");
});

test("Live fails after Stop, discard never uploads the recording", async ({
  page,
}) => {
  const { mic, stop, mode, uploads } = await visit(page);
  await mic.click();
  await expect(stop).toBeVisible();
  await page.waitForTimeout(530);
  await stop.click();
  await page.evaluate(() =>
    (window as any).speech.onerror({ error: "network" }),
  );
  await expect(mode).toHaveValue("clinic");
  await expect(
    page.getByRole("button", { name: "Use Clinic", exact: true }),
  ).toBeVisible();
  await page.getByRole("button", { name: "Discard", exact: true }).click();
  await expect(mic).toBeEnabled();
  expect(uploads).toEqual([]);
});

test("A late tap at the old Stop position cannot discard the recovered recording", async ({
  page,
}) => {
  const { mic, stop, uploads } = await visit(page);
  await mic.click();
  await expect(stop).toBeVisible();
  const box = (await stop.boundingBox())!;
  await page.waitForTimeout(600);
  await page.evaluate(() => {
    const s = (window as any).speech;
    s.onaudioend();
    s.onend();
  });
  const recover = page.getByRole("button", { name: "Use Clinic", exact: true });
  await expect(recover).toBeVisible();
  await page.mouse.click(box.x + box.width / 2, box.y + box.height / 2);
  await expect(recover).toBeVisible();
  expect(uploads).toEqual([]);
});

test("Startup error goes directly to a fresh Clinic recording", async ({
  page,
}) => {
  const { mic, stop, mode, notes, uploads } = await visit(page);
  await page.evaluate(() => {
    (window as any).startFailure = true;
  });
  await mic.click();
  await expect(stop).toBeVisible();
  await expect(page.getByText(/Clinic is listening/)).toBeVisible();
  await expect(mode).toHaveValue("clinic");
  await page.waitForTimeout(700);
  await stop.click();
  const useClinic = page.getByRole("button", {
    name: "Use Clinic",
    exact: true,
  });
  await expect(useClinic).toBeVisible();
  expect(uploads).toEqual([]);
  await useClinic.click();
  await expect(notes).toHaveValue("From clinic");
  expect(uploads).toEqual(["?language=en"]);
});

test("An unanswered recovery offer expires without uploading or editing the note", async ({
  page,
}) => {
  await page.clock.install();
  const { mic, stop, notes, uploads } = await visit(page);
  await notes.fill("Original");
  await mic.click();
  await expect(stop).toBeVisible();
  await page.waitForTimeout(600);
  await stop.click();
  await page.evaluate(() => (window as any).speech.onend());
  const recover = page.getByRole("button", { name: "Use Clinic", exact: true });
  await expect(recover).toBeVisible();
  await page.clock.fastForward(61000);
  await expect(recover).toHaveCount(0);
  await expect(page.getByText(/discarded after one minute/)).toBeVisible();
  await expect(notes).toHaveValue("Original");
  await expect(mic).toBeEnabled();
  expect(uploads).toEqual([]);
});

test("A stalled pack check leaves Clinic available and eventually enables Live", async ({
  page,
}) => {
  await page.addInitScript(() => {
    (window as any).localPack = new Promise(() => {});
  });
  const { mic, mode } = await visit(page);
  await mode.selectOption("clinic");
  await expect(mic).toBeEnabled();
  await mode.selectOption("live");
  await expect(mic).toBeEnabled({ timeout: 5000 });
});

test("Offline speech is installed only by explicit action and is verified before use", async ({
  page,
}) => {
  await page.addInitScript(() => {
    (window as any).localPack = "downloadable";
  });
  const { mic, stop } = await visit(page);
  const install = page.getByRole("button", { name: "Set up offline speech" });
  await expect(install).toBeVisible();
  expect(await page.evaluate(() => (window as any).installed)).toBeUndefined();
  await page.evaluate(() => {
    (window as any).installFails = true;
  });
  await install.click();
  await expect(page.getByText(/Download failed/)).toBeVisible();
  await page.evaluate(() => {
    (window as any).installFails = false;
  });
  await page.getByRole("button", { name: "Retry offline setup" }).click();
  await expect(page.getByText(/runs on this device/)).toBeVisible();
  await mic.click();
  await expect(stop).toBeVisible();
  expect(
    await page.evaluate(() => [
      (window as any).installed,
      (window as any).speech.processLocally,
    ]),
  ).toEqual(["en-IN", true]);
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
    s.onaudioend();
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
