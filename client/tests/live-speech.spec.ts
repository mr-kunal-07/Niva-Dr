import { test, expect } from "@playwright/test";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { setupSpeechTests } from "./speech-harness";

const visit = setupSpeechTests();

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
