import { test, expect, type Page } from "@playwright/test";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { setupSpeechTests } from "./speech-harness";

const visit = setupSpeechTests();
async function recorder(page: Page, scenario = "conversation") {
  const { uploads, drafts } = await visit(page, scenario);
  page.on("request", (request) => {
    if (
      request.method() === "POST" &&
      new URL(request.url()).pathname === "/api/consultation-assistant"
    )
      uploads.push("Transcript submitted before review");
  });
  const button = (name: string) =>
    page.getByRole("button", { name, exact: true });
  await button("Record conversation").click();
  const start = page.getByRole("button", {
    name: /^(Start|Continue) recording$/,
  });
  const consent = page.getByLabel("Everyone agrees to recording");
  await expect(start).toBeDisabled();
  await consent.check();
  await expect(start).toBeEnabled();
  const transcript = page.getByLabel("Consultation transcript", {
    exact: true,
  });
  return {
    start,
    transcript,
    cancel: button("Cancel recording"),
    stop: button("Stop recording"),
    uploads,
    drafts,
  };
}

test("Stop appends only final words, Cancel drops only the new audio, and confirmed words survive a decoder failure", async ({
  page,
}) => {
  await page.setViewportSize({ width: 320, height: 690 });
  const { start, stop, cancel, transcript, uploads, drafts } =
    await recorder(page);
  await transcript.fill("Prior text");
  await page.evaluate(() => {
    const media = navigator.mediaDevices;
    const get = media.getUserMedia.bind(media);
    media.getUserMedia = async (...args) => {
      const stream = await get(...args);
      (window as any).track = stream.getAudioTracks()[0];
      (window as any).failTest = undefined;
      return stream;
    };
  });
  for (const action of ["cancel", "stop", "error"]) {
    await start.click();
    await expect(stop).toBeVisible();
    await page.waitForFunction(() => !!(window as any).failTest);
    if (action === "cancel") await cancel.click();
    else if (action === "stop") await stop.click();
    else await page.evaluate(() => (window as any).failTest());
    await expect(transcript).toBeEditable();
    await expect(transcript).toHaveValue(
      action === "cancel"
        ? "Prior text"
        : action === "stop"
          ? "Prior text\nconfirmed words"
          : "Prior text\nconfirmed words\nstable words",
    );
    expect(await page.evaluate(() => (window as any).track.readyState)).toBe(
      "ended",
    );
  }
  await expect(page.getByText(/TinyASR could not finish/)).toBeVisible();
  expect(uploads).toEqual([]);
  expect(drafts.join("")).not.toMatch(
    /Prior text|confirmed words|stable words|provisional words/,
  );
});

test("Leaving the page stops the microphone and preserves the final transcript for review", async ({
  page,
}) => {
  const { start, stop, transcript, uploads } = await recorder(page);
  await start.click();
  await expect(stop).toBeVisible();
  await page.waitForFunction(() => !!(window as any).failTest);
  await page.evaluate(() => {
    Object.defineProperty(document, "hidden", {
      value: true,
      configurable: true,
    });
    document.dispatchEvent(new Event("visibilitychange"));
  });
  await expect(transcript).toHaveValue("confirmed words");
  await expect(page.getByText(/Recording stopped when you left/)).toBeVisible();
  expect(uploads).toEqual([]);
});

test("A late microphone permission grant cannot revive a cancelled recording", async ({
  page,
}) => {
  const { start, cancel, transcript, uploads } = await recorder(page);
  await page.evaluate(() => {
    const media = navigator.mediaDevices;
    const get = media.getUserMedia.bind(media);
    media.getUserMedia = async (...args) => {
      const stream = await get(...args);
      (window as any).track = stream.getAudioTracks()[0];
      return new Promise<MediaStream>((resolve) => {
        (window as any).grant = () => resolve(stream);
      });
    };
  });
  await transcript.fill("Reviewed");
  await start.click();
  await page.waitForFunction(() => !!(window as any).grant);
  await cancel.click();
  await page.evaluate(() => (window as any).grant());
  await expect
    .poll(() => page.evaluate(() => (window as any).track.readyState))
    .toBe("ended");
  await expect(transcript).toHaveValue("Reviewed");
  expect(uploads).toEqual([]);
});

const pcmDir = process.env.NIVA_EN_IN_PCM_DIR;
test("TinyASR keeps both Indian English utterances across the old 30-second capture limit", async ({
  page,
}) => {
  test.skip(
    !pcmDir,
    "Provide the same local en-IN benchmark clips used in live-speech.spec.ts",
  );
  test.setTimeout(155000);
  const { start, stop, transcript, uploads, drafts } = await recorder(
    page,
    "real",
  );
  const samples = ["in002.pcm", "in010.pcm"].map((name) =>
    readFileSync(resolve(pcmDir!, name)).toString("base64"),
  );
  await page.evaluate((clips) => {
    navigator.mediaDevices.getUserMedia = async () => {
      const ctx = new AudioContext({ sampleRate: 48000 });
      const dst = ctx.createMediaStreamDestination();
      const turns = clips.map((clip) => {
        const bytes = Uint8Array.from(atob(clip), (char) => char.charCodeAt(0));
        const src = ctx.createBufferSource();
        src.buffer = ctx.createBuffer(1, bytes.length / 2, 16000);
        src.buffer.copyToChannel(
          Float32Array.from(new Int16Array(bytes.buffer), (v) => v / 32768),
          0,
        );
        src.connect(dst);
        return src;
      });
      await ctx.resume();
      (window as any).play = () =>
        new Promise<void>((done) => {
          turns[1].onended = () => done();
          turns[0].start(ctx.currentTime + 0.25);
          turns[1].start(ctx.currentTime + 30.5);
        });
      (window as any).closeAudio = () => ctx.close();
      return dst.stream;
    };
  }, samples);
  await start.click();
  await expect(stop).toBeVisible();
  await page.evaluate(() => (window as any).play());
  await stop.click();
  await expect(transcript).toHaveValue(
    /I feel more positive and refreshed[\s\S]*fine.*what about you/i,
    { timeout: 65000 },
  );
  await page.evaluate(() => (window as any).closeAudio());
  expect(uploads).toEqual([]);
  expect(drafts.join("")).not.toMatch(
    /positive and refreshed|what about you|base64/i,
  );
});
