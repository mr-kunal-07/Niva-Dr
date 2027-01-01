import { test, expect } from "@playwright/test";
import { readFile } from "node:fs/promises";
import { PDFDocument } from "pdf-lib";

test.use({
  baseURL: "http://127.0.0.1:18787",
  launchOptions: {
    executablePath: process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH,
  },
});
for (const width of [1360, 320]) {
  test(
    "Conversation privacy, review, PDF and sharing at " + width,
    async ({ page: p, request }) => {
      test.setTimeout(60000);
      if (!process.env.DATABASE_URL?.includes("@127.0.0.1:55439/"))
        throw Error("Use the local QA instance");
      p.setDefaultTimeout(8000);
      const headers = { "X-Niva": "1" };
      const unauthorized = await request.post("/api/consultation-assistant", {
        headers,
        data: { consent: true, transcript: "test" },
      });
      expect(unauthorized.status()).toBe(401);
      const endpoint = (await (await p.request.get("/api/session")).json())
        .setup
        ? "setup"
        : "login";
      expect(
        (
          await p.request.post("/api/" + endpoint, {
            headers,
            data: {
              email: "doctor@example.test",
              password: "QA-only! Test 50201",
            },
          })
        ).ok(),
      ).toBeTruthy();
      const patient = await (
        await p.request.post("/api/patients", {
          headers,
          data: {
            name: "Demo Recording " + Date.now().toString().slice(-7),
            phone: "91" + Date.now().toString().slice(-8),
            dob: "1989-10-01",
            gender: "Unspecified",
          },
        })
      ).json();
      expect(patient.id).toBeTruthy();
      const path = "/patients/" + patient.id;
      const cfg = await p.request.get("/api/consultation-assistant");
      expect((await cfg.json()).enabled).toBe(true);
      expect(cfg.headers()["cache-control"]).toContain("no-store");
      const denied = await p.request.post("/api/consultation-assistant", {
        headers,
        data: { consent: false, transcript: "declined" },
      });
      expect(denied.status()).toBe(400);
      const errors: string[] = [],
        writes: string[] = [],
        formatted: string[] = [],
        external: string[] = [];
      p.on("pageerror", (e) => errors.push(e.message));
      p.on("request", (r) => {
        const u = new URL(r.url());
        if (u.protocol.startsWith("http") && u.host !== "127.0.0.1:18787")
          external.push(u.host);
        if (r.method() === "GET") return;
        if (u.pathname === "/api/consultation-assistant")
          formatted.push(r.postData() || "");
        else writes.push(r.postData() || "");
      });
      await p.addInitScript((supported) => {
        const w = window as any;
        w.pdfLabels = [];
        const draw = CanvasRenderingContext2D.prototype.fillText;
        CanvasRenderingContext2D.prototype.fillText = function (
          text,
          x,
          y,
          max,
        ) {
          w.pdfLabels.push(text);
          draw.call(this, text, x, y, max);
        };
        Object.defineProperty(navigator, "canShare", {
          value: () => supported,
        });
        Object.defineProperty(navigator, "share", {
          value: async (data: ShareData) => {
            w.shared = {
              keys: Object.keys(data),
              name: data.files?.[0].name,
              size: data.files?.[0].size,
              type: data.files?.[0].type,
            };
          },
        });
      }, width === 320);
      await p.setViewportSize({ width, height: width === 320 ? 700 : 900 });
      const button = (name: string) =>
        p.getByRole("button", { name, exact: true });
      const dialog = (name: string) =>
        p.getByRole("dialog", { name, exact: true });
      const clipped = async (name: string) =>
        expect(
          await dialog(name).evaluate((el) => el.scrollWidth - el.clientWidth),
        ).toBeLessThanOrEqual(1);
      await p.goto(path);
      await button("Record visit").click();
      await p
        .getByLabel("Clinical notes", { exact: true })
        .fill("Private note");
      await button("Record conversation").click();
      const start = button("Start recording");
      await expect(start).toBeDisabled();
      const transcript =
        "Doctor: Hello. Please take a seat.\nPatient: I have a cough. I took an old tablet.\nDoctor: Take Sample-X 0.5 mg daily for two days. Drink water.\nPatient: Thank you.";
      await p
        .getByLabel("Consultation transcript", { exact: true })
        .fill(transcript);
      await expect(button("Generate report")).toBeDisabled();
      await p.getByLabel("Everyone agrees to recording").check();
      await clipped("Record conversation");
      expect(formatted).toHaveLength(0);
      await button("Generate report").click();
      const draft = dialog("Consultation report");
      await expect(draft).toBeVisible();
      expect(formatted.map((text) => JSON.parse(text))).toEqual([
        { transcript, consent: true },
      ]);
      await expect(draft.getByLabel("Review Reason for visit")).toHaveValue(
        "Cough.",
      );
      await expect(
        draft.getByLabel("Review Treatment and medicines"),
      ).toHaveValue("Take Sample-X 0.5 mg daily for two days.");
      await expect(draft.getByLabel("Review Clinical notes")).toHaveValue(
        "Private note\nI took an old tablet.",
      );
      await expect(
        draft.getByLabel("Review Advice and precautions"),
      ).toHaveValue("Drink water.");
      await clipped("Consultation report");
      await p.screenshot({ path: test.info().outputPath("review.png") });
      await draft.getByText("Compare with transcript").click();
      const original = draft.getByLabel("Original conversation");
      await original.focus();
      await original.evaluate((el: HTMLTextAreaElement, keyboard) => {
        const start = el.value.indexOf("cough");
        el.setSelectionRange(start, keyboard ? start : start + 5);
      }, width === 1360);
      if (width === 1360) {
        for (let i = 0; i < 5; i++) await original.press("Shift+ArrowRight");
      }
      await draft.getByRole("button", { name: "Add selection" }).click();
      await expect(draft.getByLabel("Review Clinical notes")).toHaveValue(
        "Private note\nI took an old tablet.\ncough",
      );
      await draft.getByText("Compare with transcript").click();
      await expect(button("Apply to visit")).toBeDisabled();
      expect(writes.join(" ")).not.toContain("Sample-X");
      const review = draft.getByRole("checkbox");
      await review.check();
      await draft
        .getByLabel("Review Treatment and medicines")
        .fill("Reviewed instruction A");
      await expect(button("Apply to visit")).toBeDisabled();
      await review.check();
      await button("Apply to visit").click();
      await expect(
        p.getByLabel("Treatment and medicines", { exact: true }),
      ).toHaveValue("Reviewed instruction A");
      await button("Save visit").click();
      await expect(dialog("Prescription")).toBeVisible();
      await clipped("Prescription");
      const reportButton = dialog("Prescription").getByRole("button", {
        name: "Download visit report PDF",
      });
      await expect(reportButton).toBeEnabled();
      const [reportItem] = await Promise.all([
        p.waitForEvent("download"),
        reportButton.click(),
      ]);
      const reportPDF = await PDFDocument.load(
        await readFile((await reportItem.path())!),
      );
      expect(reportPDF.getTitle()).toBe("Consultation report");
      expect(reportItem.suggestedFilename()).toMatch(/^Visit-report-/);
      const printedReport = await p.evaluate(() =>
        (window as any).pdfLabels.join(" "),
      );
      expect(printedReport).toContain("Reason for visit");
      expect(printedReport).toContain("Cough.");
      expect(printedReport).toContain("Reviewed instruction A");
      expect(printedReport).not.toMatch(
        /Private note|old tablet|Sample-X|Thank you|Patient:|Doctor:/,
      );
      const download = button("Download prescription PDF");
      await expect(download).toBeEnabled();
      const [item] = await Promise.all([
        p.waitForEvent("download"),
        download.click(),
      ]);
      const pdf = await readFile((await item.path())!);
      expect((await PDFDocument.load(pdf)).getPageCount()).toBe(1);
      const rendered = await p.evaluate(() =>
        (window as any).pdfLabels.join(" "),
      );
      expect(rendered).toContain("Reviewed instruction A");
      expect(rendered).toContain("Drink water");
      expect(rendered).not.toMatch(
        /Private note|old tablet|Sample-X|Thank you|my cough|Patient:/,
      );
      const share = dialog("Prescription").getByRole("button", {
        name: "Share on WhatsApp",
      });
      await expect(share).toBeDisabled();
      await dialog("Prescription").getByRole("checkbox").check();
      await share.click();
      if (width === 320) {
        expect(await p.evaluate(() => (window as any).shared)).toEqual({
          keys: ["files"],
          type: "application/pdf",
          name: item.suggestedFilename(),
          size: pdf.length,
        });
      } else {
        await expect(
          p.getByRole("link", { name: "Open WhatsApp chat" }),
        ).toHaveAttribute("href", /^https:\/\/wa\.me\/\d+$/);
      }
      await button("Done").click();
      const saved = await (await p.request.get("/api" + path)).json();
      expect(saved.visits[0].treatment).toBe("Reviewed instruction A");
      expect(JSON.stringify(saved.visits[0])).not.toMatch(
        /Patient:|Thank you|Sample-X|Doctor:/,
      );
      expect(writes.join(" ")).not.toMatch(
        /Patient:|Thank you|Sample-X|Doctor:/,
      );
      expect(external).toEqual([]);
      expect(errors).toEqual([]);
      if (width === 320) {
        await button("Record visit").click();
        await button("Record conversation").click();
        await p.getByLabel("Everyone agrees to recording").check();
        await p
          .getByLabel("Consultation transcript", { exact: true })
          .fill("Patient: I have a headache.");
        await button("Generate report").click();
        await expect(
          draft.getByLabel("Review Treatment and medicines"),
        ).toHaveValue("");
        await draft.getByRole("checkbox").check();
        await button("Apply to visit").click();
        await button("Save visit").click();
        const noRx = dialog("Visit report");
        await expect(noRx).toBeVisible();
        await expect(noRx.getByText("Download visit report PDF")).toBeVisible();
        await expect(
          noRx.getByRole("button", { name: "Download prescription PDF" }),
        ).toHaveCount(0);
        await expect(
          noRx.getByRole("button", { name: "Share on WhatsApp" }),
        ).toHaveCount(0);
        await button("Done").click();
      }
    },
  );
}

test("Gemini report consent tracks this transcript and failures allow manual review", async ({
  page: p,
}) => {
  await p.setViewportSize({ width: 360, height: 720 });
  let sends = 0;
  await p.route("**/api/**", async (route) => {
    const r = route.request(),
      path = new URL(r.url()).pathname;
    if (path === "/api/consultation-assistant") {
      if (r.method() === "GET")
        return route.fulfill({
          json: { enabled: true, provider: "Gemini", external: true },
        });
      sends++;
      expect(r.postDataJSON()).toEqual({
        consent: true,
        geminiConsent: true,
        transcript: "Patient: Cough.",
      });
      if (sends === 1)
        return route.fulfill({ status: 502, json: { error: "Test outage" } });
      return route.fulfill({
        json: {
          provider: "Gemini",
          complaint: "Cough.",
          notes: "",
          advice: "",
          medicines: [],
          warnings: [],
        },
      });
    }
    if (path === "/api/session")
      return route.fulfill({ json: { user: { email: "doc@example.test" } } });
    if (path === "/api/patients/demo")
      return route.fulfill({
        json: {
          patient: {
            id: "demo",
            number: 1002,
            name: "Fictional visit",
            dob: "1992-04-12",
            gender: "Unspecified",
            phone: "9000000000",
            createdAt: new Date().toISOString(),
            visitCount: 0,
          },
          visits: [],
        },
      });
    return route.fulfill({
      json: {
        version: 0,
        items: [],
        clinicName: "Demo Clinic",
        appointments: [],
        templates: [],
        suggestions: [],
        channels: {},
        reminders: [],
      },
    });
  });
  await p.goto("/patients/demo");
  const btn = (name: string) => p.getByRole("button", { name, exact: true });
  await btn("Record visit").click();
  await btn("Record conversation").click();
  await p.getByLabel("Everyone agrees to recording").check();
  const field = p.getByLabel("Consultation transcript", { exact: true });
  await field.fill("Patient: Hello.");
  const share = p.getByLabel("Everyone agrees to send this transcript");
  await expect(btn("Generate report")).toBeDisabled();
  await share.check();
  await field.fill("Patient: Cough.");
  await expect(share).not.toBeChecked();
  expect(sends).toBe(0);
  await share.check();
  await btn("Generate report").click();
  await expect(p.getByText(/Could not verify the report/)).toBeVisible();
  await expect(field).toHaveValue("Patient: Cough.");
  await expect(share).not.toBeChecked();
  await expect(btn("Fill manually")).toBeEnabled();
  await share.check();
  await btn("Generate report").click();
  const modal = p.getByRole("dialog", {
    name: "Consultation report",
    exact: true,
  });
  await expect(modal.getByText("Draft · Gemini")).toBeVisible();
  await expect(modal.getByLabel("Review Reason for visit")).toHaveValue(
    "Cough.",
  );
  await expect(modal.getByText("Demo Clinic")).toBeVisible();
  await expect(btn("Apply to visit")).toBeDisabled();
  expect(sends).toBe(2);
});
