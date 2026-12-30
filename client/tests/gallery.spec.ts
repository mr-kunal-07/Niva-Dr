import { test, expect } from "@playwright/test";
import { PDFDocument } from "pdf-lib";
test.use({
  baseURL: "http://127.0.0.1:18787",
  viewport: { width: 320, height: 680 },
  isMobile: true,
  hasTouch: true,
  launchOptions: {
    executablePath: process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH,
  },
});
test("mobile reports load on demand, pinch, page and recover", async ({
  page: p,
}) => {
  if (!process.env.DATABASE_URL?.includes("@127.0.0.1:55439/"))
    throw Error("Run against the isolated QA cluster");
  p.setDefaultTimeout(7000);
  const errors: string[] = [];
  p.on("pageerror", (e) => errors.push(e.message));
  const headers = { "X-Niva": "1" };
  const setup = (await (await p.request.get("/api/session")).json()).setup;
  const login = await p.request.post("/api/" + (setup ? "setup" : "login"), {
    headers,
    data: { email: "doctor@example.test", password: "QA-only! Test 50201" },
  });
  expect(login.ok()).toBeTruthy();
  const patient = await (
    await p.request.post("/api/patients", {
      headers,
      data: {
        name: "Gallery " + Date.now(),
        dob: "1992-04-08",
        phone: "9812345678",
        gender: "Unspecified",
      },
    })
  ).json();
  expect(patient.id).toBeTruthy();
  const path = "/patients/" + patient.id;
  const pdf = await PDFDocument.create();
  for (const page of ["First", "Second"])
    pdf.addPage([360, 480]).drawText(page, { x: 50, y: 350 });
  const images = await p.evaluate(() => {
    const canvas = document.createElement("canvas");
    canvas.width = 260;
    canvas.height = 320;
    const ctx = canvas.getContext("2d")!;
    ctx.fillStyle = "orange";
    ctx.fillRect(0, 0, 260, 320);
    return [canvas.toDataURL("image/png"), canvas.toDataURL("image/jpeg")];
  });
  const attachments = [
    { name: "Scan.png", data: images[0] },
    {
      name: "Prescription.pdf",
      data:
        "data:application/pdf;base64," +
        Buffer.from(await pdf.save()).toString("base64"),
    },
    { name: "Photograph" + "a".repeat(102) + ".jpg", data: images[1] },
  ];
  const saved = await p.request.post("/api" + path + "/visits", {
    headers,
    data: { visitedOn: "2025-02-11", complaint: "Report review", attachments },
  });
  expect(saved.ok()).toBeTruthy();
  const downloads: string[] = [];
  p.on("request", (req) => {
    if (req.url().includes("/attachments/"))
      downloads.push(req.headers()["x-niva"]);
  });
  const button = (name: string) => p.getByRole("button", { name, exact: true });
  const dialog = p.getByRole("dialog");
  const sheet = p.locator(".report-stage canvas");
  const open = async (name: string) =>
    p.locator(".phone-reports button").filter({ hasText: name }).click();
  await p.goto(path);
  await button("Reports").click();
  await expect(p.locator(".phone-reports .line-item")).toHaveCount(3);
  expect(downloads).toHaveLength(0);
  await open("Scan.png");
  await expect(sheet).toBeVisible();
  expect(downloads).toEqual(["1"]);
  await button("Zoom in").click();
  await expect(button("Fit to screen")).toHaveText("150%");
  await button("Fit to screen").click();
  const cdp = await p.context().newCDPSession(p);
  for (const dx of [30, 65, 80]) {
    await cdp.send("Input.dispatchTouchEvent", {
      type: dx === 30 ? "touchStart" : "touchMove",
      touchPoints: [
        { x: 160 - dx, y: 290, id: 1 },
        { x: 160 + dx, y: 290, id: 2 },
      ],
    });
  }
  await cdp.send("Input.dispatchTouchEvent", {
    type: "touchEnd",
    touchPoints: [],
  });
  await expect(button("Fit to screen")).not.toHaveText("100%");
  await button("Fit to screen").click();
  const download = p.waitForEvent("download");
  await button("Download").click();
  expect((await download).suggestedFilename()).toBe("Scan.png");
  await button("Close").click();
  await expect(sheet).toHaveCount(0);
  await open("Prescription.pdf");
  await expect(sheet).toBeVisible();
  await expect(button("Previous page")).toBeDisabled();
  await button("Next page").click();
  await expect(sheet).toBeVisible();
  await expect(sheet).toHaveAttribute("aria-label", /Page 2/);
  await expect(button("Next page")).toBeDisabled();
  await expect(dialog).toContainText("Page 2 of 2");
  for (const [width, height] of [
    [320, 560],
    [680, 330],
    [390, 844],
  ]) {
    await p.setViewportSize({ width, height });
    await expect(button("Close")).toBeInViewport();
    await expect(button("Download")).toBeInViewport();
    expect(
      await dialog.evaluate(
        (d) =>
          d.scrollWidth <= d.clientWidth + 1 &&
          d.scrollHeight <= d.clientHeight + 1,
      ),
    ).toBeTruthy();
  }
  await p.screenshot({ path: "test-results/mobile-gallery.png" });
  await p.keyboard.press("Escape");
  await p.route("**/attachments/*", (route) => route.fulfill({ status: 404 }), {
    times: 1,
  });
  await open("Photograph");
  await expect(dialog.getByRole("alert")).toBeVisible();
  await button("Try again").click();
  await expect(sheet).toBeVisible();
  const next = (await button("Next report").isEnabled())
    ? "Next report"
    : "Previous report";
  await button(next).click();
  await expect(dialog.locator(".file-heading")).not.toContainText("Photograph");
  await expect(sheet).toBeVisible();
  await button("Close").click();
  const beforeGrid = downloads.length;
  await button("Grid view").click();
  await expect(p.locator(".report-grid .report-card")).toHaveCount(3);
  await p.locator(".report-grid").scrollIntoViewIfNeeded();
  await expect(p.locator(".report-grid canvas:visible")).toHaveCount(2);
  await expect(p.locator(".report-grid .file-pdf")).toHaveCount(1);
  expect(downloads.length - beforeGrid).toBe(2);
  await button("List view").click();
  await expect(p.locator(".report-grid canvas")).toHaveCount(0);
  expect(errors).toEqual([]);
});
