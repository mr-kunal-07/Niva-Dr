import { test, expect } from "@playwright/test";
import { readFile } from "node:fs/promises";
import { PDFDocument } from "pdf-lib";
test.use({
  baseURL: "http://127.0.0.1:18787",
  timezoneId: "America/Los_Angeles",
  launchOptions: {
    executablePath: process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH,
  },
});
test("consultation draft, corrections, payments, documents, reminders and dashboard", async ({
  page: p,
  request,
}) => {
  test.setTimeout(60000);
  if (!process.env.DATABASE_URL?.includes("@127.0.0.1:55439/"))
    throw Error("Use local QA");
  p.setDefaultTimeout(5000);
  const errors: string[] = [];
  p.on("pageerror", (e) => errors.push(e.message));
  const headers = { "X-Niva": "1" };
  const setup = (await (await p.request.get("/api/session")).json()).setup;
  const login = await p.request.post("/api/" + (setup ? "setup" : "login"), {
    headers,
    data: { email: "doctor@example.test", password: "QA-only! Test 50201" },
  });
  expect(login.ok()).toBeTruthy();
  const name = "Demo Visit " + Date.now().toString().slice(-6);
  const patient = await (
    await p.request.post("/api/patients", {
      headers,
      data: {
        name,
        phone: "9123450123",
        dob: "1985-03-04",
        gender: "Unspecified",
        whatsappConsent: true,
      },
    })
  ).json();
  const path = "/patients/" + patient.id;
  const button = (name: string) => p.getByRole("button", { name, exact: true });
  const field = (name: string) => p.getByLabel(name, { exact: true });
  const day = (offset = 0) =>
    new Date(Date.now() + 19800000 + offset * 86400000)
      .toISOString()
      .slice(0, 10);
  const display = (offset = 0) => day(offset).split("-").reverse().join("/");
  const info = async () => await (await p.request.get("/api" + path)).json();
  const dashboard = async () =>
    await (await p.request.get("/api/dashboard?period=day")).json();
  const baseline = await dashboard();
  expect(typeof baseline.paid).toBe("number");
  await p.goto(path);
  await expect(
    p.getByRole("link", { name: "Call", exact: true }),
  ).toHaveAttribute("href", "tel:+919123450123");
  await expect(
    p.getByRole("link", { name: "WhatsApp", exact: true }),
  ).toHaveAttribute("href", "https://wa.me/919123450123");
  await p.getByRole("link", { name: "Appointment", exact: true }).click();
  await expect(p.getByRole("dialog")).toContainText(name);
  await p.goto(path);
  await button("Record visit").click();
  await field("Reason for visit *").fill("Review");
  await field("Treatment and medicines").fill("Sample treatment");
  await field("Clinical notes").fill("Draft recover");
  await expect(p.getByText("Draft saved", { exact: true })).toBeVisible();
  await p.reload();
  await p.setViewportSize({ width: 320, height: 740 });
  await button("Resume draft").click();
  await expect(field("Clinical notes")).toHaveValue("Draft recover");
  await expect(p.getByRole("dialog")).toBeVisible();
  expect(
    await p
      .getByRole("dialog")
      .evaluate((el) => el.scrollWidth - el.clientWidth),
  ).toBeLessThanOrEqual(1);
  await p.screenshot({ path: "test-results/mobile-visit-editor.png" });
  await p.setViewportSize({ width: 1360, height: 880 });
  await p.getByText("Templates", { exact: true }).click();
  await field("Template name").fill(name);
  await button("Save template").click();
  await expect(button(name)).toBeVisible();
  await p.getByText("Templates", { exact: true }).click();
  await field("Total charge (₹)").fill("320.50");
  await field("Amount paid (₹)").fill("321");
  await field("Payment method").selectOption("UPI");
  await button("Save visit").click();
  await expect(p.getByRole("alert")).toContainText("exceed");
  await field("Amount paid (₹)").fill("105.45");
  await field("Follow-up date").fill(display(2));
  await p.getByLabel(/Schedule a reminder after/).check();
  const content = Buffer.from("%PDF-1.4\n%%EOF");
  await field("Attach reports").setInputFiles({
    name: "report.pdf",
    mimeType: "application/pdf",
    buffer: content,
  });
  await button("Save visit").click();
  await expect(
    p.getByRole("dialog", { name: "Schedule reminder" }),
  ).toBeVisible();
  await expect(field("Follow-up date")).toHaveValue(display(2));
  await p
    .getByRole("dialog")
    .getByRole("button", { name: "Close" })
    .first()
    .click();
  await expect(button("Resume draft")).toHaveCount(0);
  const original = (await info()).visits[0];
  expect(original.amountPaid).toBe("105.45");
  expect((await dashboard()).paid - baseline.paid).toBeCloseTo(105.45, 2);
  expect(
    (
      await request.get(
        "/api" +
          path +
          "/visits/" +
          original.id +
          "/attachments/" +
          original.attachments[0].id,
      )
    ).status(),
  ).toBe(401);
  const file = p.waitForEvent("download");
  await button("report.pdf").click();
  expect(await readFile(await (await file).path())).toEqual(content);
  await button("Edit visit").click();
  await field("Reason for visit *").fill("Corrected");
  await field("Treatment and medicines").fill(
    "Sample treatment\n" + "नमस्ते ".repeat(400),
  );
  await field("Amount paid (₹)").fill("120");
  await button("Save correction").click();
  await expect(p.getByRole("heading", { name: "Corrected" })).toBeVisible();
  await button("Revision history").click();
  await expect(p.getByRole("dialog")).toContainText("Review");
  await expect(p.getByRole("dialog")).toContainText("105.45");
  await button("Close").click();
  const pdf = p.waitForEvent("download");
  await button("Prescription PDF").click();
  expect(
    (
      await PDFDocument.load(await readFile(await (await pdf).path()))
    ).getPageCount(),
  ).toBeGreaterThan(1);
  await p.evaluate(() => {
    window.print = () => {
      document.body.dataset.print =
        document.querySelector(".printed-visit")?.textContent || "";
      window.dispatchEvent(new Event("afterprint"));
    };
  });
  await button("Print summary").click();
  await expect(p.locator("body")).toHaveAttribute("data-print", /Corrected/);
  await button("Record visit").click();
  await button("Copy previous medicines").click();
  await expect(field("Treatment and medicines")).toHaveValue(/नमस्ते/);
  await field("Treatment and medicines").fill("");
  await p.getByText("Templates", { exact: true }).click();
  await button(name).click();
  await expect(field("Reason for visit *")).toHaveValue("Review");
  await button("Save visit").click();
  await expect(p.locator(".visit")).toHaveCount(2);
  await button("Record visit").click();
  await p.getByText("Frequent medicines", { exact: true }).click();
  await button("Sample treatment").click();
  await expect(field("Treatment and medicines")).toHaveValue(
    "Sample treatment",
  );
  await button("Discard draft").click();
  await button("Confirm discard").click();
  await expect(p.getByRole("dialog")).toHaveCount(0);
  await expect(button("Resume draft")).toHaveCount(0);
  await p.goto("/");
  await button("Collapse sidebar").click();
  await p.reload();
  await expect(button("Expand sidebar")).toBeVisible();
  await button("Expand sidebar").click();
  await button("Yesterday").click();
  await expect(p.locator(".metric")).toHaveCount(4);
  await button("Custom date").click();
  await field("From").fill(display());
  await expect(p.locator(".revenue-chart")).toBeVisible();
  await expect(p.locator(".metric").nth(2)).toContainText(
    "₹" + (baseline.paid + 120).toLocaleString("en-IN"),
  );
  await expect(p.locator(".daily-revenue")).toContainText("Previous day");
  await button("Revenue details").click();
  const details = p.getByRole("dialog");
  await expect(details).toContainText("Selected period");
  await expect(details).toContainText("Previous day");
  await p.keyboard.press("Escape");
  await expect(details).toHaveCount(0);
  await field("From").fill(display(1));
  await expect(p.getByRole("alert")).toBeVisible();
  await button("7 days").click();
  await expect(p.locator(".revenue-chart")).toBeVisible();
  await p.screenshot({
    path: "test-results/paid-dashboard.png",
    fullPage: true,
  });
  for (const width of [320, 390, 768, 1024, 1360]) {
    await p.setViewportSize({ width, height: 830 });
    expect(
      await p.evaluate(() => document.documentElement.scrollWidth - innerWidth),
    ).toBeLessThanOrEqual(0);
  }
  await field("Search patients").fill(name);
  await p.locator(".matches").getByText(name).click();
  await expect(p).toHaveURL(new RegExp(patient.id));
  expect(errors).toEqual([]);
});
