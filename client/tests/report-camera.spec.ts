import { expect, test } from "@playwright/test";
import { readFile } from "node:fs/promises";

test.use({
  baseURL: "http://127.0.0.1:18787",
  viewport: { width: 360, height: 740 },
  launchOptions: {
    executablePath: process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH,
    args: [
      "--use-fake-device-for-media-stream",
      "--use-fake-ui-for-media-stream",
    ],
  },
});

test("capture, retake and save named reports with camera cleanup and upload fallback", async ({
  page,
  request,
}) => {
  test.setTimeout(60000);
  if (!process.env.DATABASE_URL?.includes("@127.0.0.1:55439/"))
    throw Error("Use local QA");
  page.setDefaultTimeout(8000);
  const headers = { "X-Niva": "1" };
  const setup = (await (await page.request.get("/api/session")).json()).setup;
  const login = await page.request.post("/api/" + (setup ? "setup" : "login"), {
    headers,
    data: { email: "doctor@example.test", password: "QA-only! Test 50201" },
  });
  expect(login.ok()).toBeTruthy();
  const patient = await page.request.post("/api/patients", {
    headers,
    data: {
      name: "Report Camera " + Date.now(),
      phone: "9123478220",
      dob: "1988-01-02",
      gender: "Unspecified",
    },
  });
  expect(patient.ok()).toBeTruthy();
  const path = "/patients/" + (await patient.json()).id;
  const button = (name: string) =>
    page.getByRole("button", { name, exact: true });
  const camera = page.getByRole("dialog", { name: "Report camera" });
  const control = (name: string) =>
    camera.getByRole("button", { name, exact: true });
  const errors: string[] = [];
  page.on("pageerror", (e) => errors.push(e.message));
  await page.goto(path);
  // Keep references to real Chromium test tracks after the video element unmounts.
  const liveTracks = await page.evaluateHandle(() => {
    const tracks: MediaStreamTrack[] = [];
    const devices = navigator.mediaDevices;
    const open = devices.getUserMedia.bind(devices);
    devices.getUserMedia = async (constraints) => {
      const stream = await open(constraints);
      tracks.push(...stream.getVideoTracks());
      return stream;
    };
    return () => tracks.filter((t) => t.readyState === "live").length;
  });
  const active = () => liveTracks.evaluate((count) => count());
  await button("Record visit").click();
  await page.getByLabel("Reason for visit *").fill("Report review");
  await page
    .getByRole("dialog", { name: "Record visit" })
    .getByRole("button", { name: "Reports", exact: true })
    .click();
  await button("Take report photo").click();
  await expect(control("Capture photo")).toBeEnabled();
  await expect.poll(active).toBe(1);
  await control("Cancel").click();
  await expect.poll(active).toBe(0);
  await expect(page.getByLabel("Report name 1")).toHaveCount(0);

  const names = ["Platelets", "Thyroid"];
  const dimensions = () =>
    camera.locator("canvas").evaluate((el) => [el.width, el.height]);
  const output = new Map<string, number[]>();
  for (const [index, name] of names.entries()) {
    await button("Take report photo").click();
    await control("Capture photo").click();
    await expect(control("Use photo")).toBeEnabled();
    if (index === 0) {
      await control("Retake").click();
      await control("Capture photo").click();
      await expect(control("Use photo")).toBeEnabled();
      await expect.poll(active).toBe(0);
      const [w, h] = await dimensions();
      await control("Rotate").click();
      expect(await dimensions()).toEqual([h, w]);
      await control("Enhance").click();
      await expect(control("Enhance")).toHaveAttribute("aria-pressed", "true");
      await control("Original").click();
      expect(await dimensions()).toEqual([w, h]);
      await expect(control("Enhance")).toHaveAttribute("aria-pressed", "false");
      await control("Crop").click();
      await control("Crop top left").press("ArrowRight");
      await control("Cancel crop").click();
      expect(await dimensions()).toEqual([w, h]);
      await control("Crop").click();
      const handle = control("Crop top left");
      await handle.press("ArrowRight");
      const corner = (await handle.boundingBox())!;
      const x = corner.x + corner.width / 2,
        y = corner.y + corner.height / 2;
      await page.mouse.move(x, y);
      await page.mouse.down();
      await page.mouse.move(x + 24, y + 24, { steps: 4 });
      await page.mouse.up();
      await control("Done").click();
      const [cw, ch] = await dimensions();
      expect(cw).toBeLessThan(w);
      expect(ch).toBeLessThan(h);
      await control("Rotate").click();
      await control("Enhance").click();
      expect(await dimensions()).toEqual([ch, cw]);
      await control("Zoom in").click();
      await expect(control("Reset zoom")).toHaveText("150%");
    }
    output.set(name + ".jpg", await dimensions());
    await control("Use photo").click();
    await expect.poll(active).toBe(0);
    await page
      .getByLabel("Report name " + (index + 1), { exact: true })
      .fill(name);
  }
  await expect(page.getByLabel("Report name 1")).toHaveValue(names[0]);
  await button("Preview Platelets.jpg").click();
  const preview = page.getByRole("dialog", { name: "Report preview" });
  await expect(preview.getByRole("img")).toBeVisible();
  await preview.getByRole("button", { name: "Zoom in" }).click();
  await expect(preview.getByRole("slider")).toHaveValue("1.5");
  await page.setViewportSize({ width: 740, height: 360 });
  await expect(preview.getByRole("slider")).toHaveValue("1");
  await preview.getByRole("button", { name: "Close" }).click();
  await page.setViewportSize({ width: 360, height: 740 });
  await page.evaluate(() => {
    navigator.mediaDevices.getUserMedia = async () => {
      throw new DOMException("Permission denied", "NotAllowedError");
    };
  });
  await button("Take report photo").click();
  await expect(camera.getByRole("alert")).toBeVisible();
  await control("Cancel").click();
  await expect.poll(active).toBe(0);
  await expect(
    page.getByLabel("Attach reports", { exact: true }),
  ).toBeEnabled();
  const upload = page.getByLabel("Attach reports", { exact: true });
  const pdf = {
    name: "scan.pdf",
    mimeType: "application/pdf",
    buffer: Buffer.from("%PDF-1.4\n%%EOF"),
  };
  await upload.setInputFiles([pdf, pdf]);
  await expect(page.getByRole("alert")).toContainText("3 reports");
  await upload.setInputFiles(pdf);
  await expect(button("Take report photo")).toBeDisabled();
  await expect(page.getByLabel("Report name 3")).toHaveValue("scan");
  await page.getByLabel("Report name 3").fill("");
  await expect(page.getByLabel("Report name 3")).toHaveAttribute(
    "placeholder",
    "scan",
  );
  await expect(page.getByText(/Limit reached/)).toBeVisible();
  await button("Remove report 3").click();
  await expect(button("Take report photo")).toBeEnabled();
  await page.getByLabel("Report name 2").fill(names[0]);
  await button("Save visit").click();
  await expect(page.getByRole("alert")).toContainText("different name");
  await page.getByLabel("Report name 2").fill(names[1]);
  await expect(page.getByRole("alert")).toHaveCount(0);
  await page.locator(".reports").scrollIntoViewIfNeeded();
  await page.screenshot({ path: "test-results/named-reports.png" });
  await button("Save visit").click();
  await expect(
    page.getByRole("heading", { name: "Report review" }),
  ).toBeVisible();
  await page.reload();
  const visit = (await (await page.request.get("/api" + path)).json())
    .visits[0];
  expect(visit.attachments.map((f: { name: string }) => f.name).sort()).toEqual(
    names.map((name) => name + ".jpg"),
  );
  for (const f of visit.attachments) {
    const endpoint =
      "/api" + path + "/visits/" + visit.id + "/attachments/" + f.id;
    expect((await request.get(endpoint)).status()).toBe(401);
    const result = await page.request.get(endpoint, { headers });
    expect(result.ok()).toBeTruthy();
    const bytes = await result.body();
    expect(bytes.subarray(0, 3)).toEqual(Buffer.from([255, 216, 255]));
    expect(bytes.subarray(-2)).toEqual(Buffer.from([255, 217]));
    const size = await page.evaluate(async (base64) => {
      const data = Uint8Array.from(atob(base64), (c) => c.charCodeAt(0));
      const bitmap = await createImageBitmap(
        new Blob([data], { type: "image/jpeg" }),
      );
      const result = [bitmap.width, bitmap.height];
      bitmap.close();
      return result;
    }, bytes.toString("base64"));
    expect(size).toEqual(output.get(f.name));
    const download = page.waitForEvent("download");
    await button(f.name).click();
    const file = await download;
    expect(file.suggestedFilename()).toBe(f.name);
    expect(await readFile(await file.path())).toEqual(bytes);
  }
  expect(errors).toEqual([]);
});
