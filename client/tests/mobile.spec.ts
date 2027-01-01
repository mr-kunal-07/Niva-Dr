import { test, expect, type BrowserContext } from "@playwright/test";
test.use({
  baseURL: "http://127.0.0.1:18787",
  hasTouch: true,
  isMobile: true,
  viewport: { width: 390, height: 844 },
  launchOptions: {
    executablePath: process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH,
    args: [
      "--use-fake-device-for-media-stream",
      "--use-fake-ui-for-media-stream",
    ],
  },
});
const headers = { "X-Niva": "1" };
// Use the same synthetic doctor's session across otherwise isolated contexts.
// Avoid consuming the clinic's ten authentication attempts per minute.
let session: Awaited<ReturnType<BrowserContext["cookies"]>>;
test.beforeEach(async ({ page: p }) => {
  if (!process.env.DATABASE_URL?.includes("@127.0.0.1:55439/"))
    throw Error("Isolated QA database required");
  p.setDefaultTimeout(5000);
  if (session) return p.context().addCookies(session);
  const setup = (await (await p.request.get("/api/session")).json()).setup;
  const result = await p.request.post("/api/" + (setup ? "setup" : "login"), {
    headers,
    data: { email: "doctor@example.test", password: "QA-only! Test 50201" },
  });
  expect(result.ok()).toBeTruthy();
  session = await p.context().cookies();
});
test("mobile dashboard and persistent visit actions", async ({ page: p }) => {
  test.setTimeout(60000);
  const errors: string[] = [];
  p.on("pageerror", (e) => errors.push(e.message));
  const button = (name: string) => p.getByRole("button", { name, exact: true });
  const link = (name: string) => p.getByRole("link", { name, exact: true });
  const field = (name: string) => p.getByLabel(name, { exact: true });
  const sample = await (
    await p.request.post("/api/patients", {
      headers,
      data: {
        name: "Mobile test " + Date.now(),
        phone: "9876552123",
        dob: "1998-09-15",
        gender: "Unspecified",
      },
    })
  ).json();
  const path = "/patients/" + sample.id;
  await p.goto("/");
  await expect(link("Home")).toBeVisible();
  await expect(p.getByRole("navigation").getByRole("link")).toHaveCount(5);
  await expect(p.locator(".metric")).toHaveCount(4);
  await expect(p.getByText(/Today.s patient queue/i).first()).toBeInViewport();
  await p.screenshot({
    animations: "disabled",
    path: "test-results/phone-home.png",
  });
  await button("30 days").click();
  await expect(p.locator(".day")).toHaveCount(30);
  const analytics = button("Analytics");
  await expect(analytics).toHaveAttribute("aria-expanded", "true");
  await analytics.click();
  await expect(p.locator("#clinic-charts")).toBeHidden();
  await button("Daily breakdown").click();
  await expect(p.getByRole("dialog")).toContainText("Paid");
  await p.keyboard.press("Escape");
  await analytics.click();
  await expect(p.locator(".day").last()).toBeVisible();
  await p.goto(path);
  await button("Record visit").click();
  const save = button("Save visit");
  await expect(save).toBeInViewport();
  await field("Reason for visit *").fill("Test record");
  await button("Payment details").click();
  await field("Total charge (₹)").fill("900");
  await field("Amount paid (₹)").fill("300");
  await field("Payment method").selectOption("Cash");
  await button("Follow-up").click();
  await p
    .getByRole("dialog")
    .getByRole("button", { name: "Reports", exact: true })
    .click();
  await button("Tools").click();
  for (const [width, height] of [
    [320, 640],
    [360, 740],
    [430, 932],
    [390, 430],
    [770, 920],
    [771, 920],
    [844, 390],
    [390, 844],
  ]) {
    await p.setViewportSize({ width, height });
    await expect(field("Reason for visit *")).toHaveValue("Test record");
    await expect(field("Total charge (₹)")).toHaveValue("900");
    if (width <= 770) {
      await field("Clinical notes").focus();
      await p.waitForTimeout(240);
      await expect(save).toBeInViewport({ ratio: 0.98 });
      const modal = p.getByRole("dialog");
      expect(
        await modal.evaluate((n) => n.scrollWidth - n.clientWidth),
      ).toBeLessThanOrEqual(1);
      await p.screenshot({
        animations: "disabled",
        path: "test-results/phone-visit-" + width + "-" + height + ".png",
      });
    }
  }
  if (await field("Dictation mode").isEnabled())
    await field("Dictation mode").selectOption("clinic");
  await p.route("**/api/transcribe?*", async (r) => {
    await new Promise((done) => setTimeout(done, 500));
    await r.fulfill({ json: { text: "Test note" } });
  });
  await button("Dictate Clinical notes").click();
  await p.waitForTimeout(1100);
  await expect(save).toBeDisabled();
  await p.getByRole("button", { name: /Stop recording/ }).click();
  await expect(field("Clinical notes")).toHaveValue("Test note");
  await expect(save).toBeEnabled();
  await save.click();
  await expect(p.getByRole("dialog")).toHaveCount(0);
  await expect(p.getByText("Test record", { exact: true })).toBeVisible();
  expect(errors).toEqual([]);
});
test("phone registration shortcuts, patient navigation and follow-up prompt", async ({
  page: p,
}) => {
  const b = (name: string) => p.getByRole("button", { name, exact: true });
  const f = (name: string) => p.getByLabel(name, { exact: true });
  const name = "Phone Registration " + Date.now();
  const day = new Date(Date.now() + 19800000 + 86400000)
    .toISOString()
    .slice(0, 10)
    .split("-")
    .reverse()
    .join("/");
  await p.goto("/patients/new");
  await f("Full name *").fill(name);
  await f("Mobile number *").fill("9100099999");
  await f("Date of birth *").fill("25/04/1995");
  await f("After registration").selectOption("visit");
  await b("Register & record visit").click();
  await f("Reason for visit *").fill("Consultation");
  await b("Follow-up").click();
  await f("Follow-up date").fill(day);
  await p.getByLabel(/Schedule a reminder after/).check();
  await b("Save visit").click();
  const dlg = p.getByRole("dialog", { name: "Schedule reminder" });
  await expect(dlg).toBeVisible();
  await dlg.getByText("Manage consent").click();
  await f("SMS").check();
  await b("Save consent").click();
  await expect(dlg).toBeVisible();
  await expect(f("Follow-up date")).toHaveValue(day);
  await dlg.getByRole("button", { name: "Close", exact: true }).first().click();
  await b("Visits").click();
  await expect(p.getByText("Consultation", { exact: true })).toBeVisible();
  await b("Details").click();
  await expect(p.getByText("25/04/1995")).toBeVisible();
  await b("Reports").click();
  await expect(p.getByText("No saved reports")).toBeVisible();
  await b("Payments").click();
  await expect(p.getByText("No charges")).toBeVisible();
  await b("Visits").click();
  await p.screenshot({
    animations: "disabled",
    path: "test-results/phone-patient.png",
  });
  await p.getByRole("navigation").getByText("Patients").click();
  await f("Search patients").fill(name);
  await expect(
    p.getByRole("link", { name: "Record visit for " + name }),
  ).toBeVisible();
  await p.getByRole("link", { name: "Record visit for " + name }).click();
  await expect(b("Save visit")).toBeVisible();
  await b("Cancel").click();
  await p.getByRole("navigation").getByText("Follow-ups").click();
  await f("Search follow-ups").fill(name);
  await p.getByRole("button", { name: /Upcoming/ }).click();
  await expect(p.getByRole("link", { name: "Call " + name })).toBeVisible();
  await p.screenshot({
    animations: "disabled",
    path: "test-results/phone-returns.png",
  });
});
test("touch gestures, reduced motion and sheets on a small phone", async ({
  page: p,
}) => {
  await p.emulateMedia({ reducedMotion: "reduce" });
  await p.setViewportSize({ width: 320, height: 640 });
  const b = (name: string) => p.getByRole("button", { name, exact: true });
  const sample = await (
    await p.request.post("/api/patients", {
      headers,
      data: {
        name: "Gesture Test " + Date.now(),
        phone: "9876552127",
        dob: "1994-04-01",
        gender: "Unspecified",
      },
    })
  ).json();
  const client = await p.context().newCDPSession(p);
  async function swipe(selector: string, dx: number, dy = 0) {
    const target = p.locator(selector).first();
    await expect(target).toBeVisible();
    await target.scrollIntoViewIfNeeded();
    const box = (await target.boundingBox())!;
    const x = box.x + box.width * 0.5 - dx / 2;
    const y = box.y + Math.min(box.height * 0.5, 45);
    for (let i = 0; i <= 5; i++)
      await client.send("Input.dispatchTouchEvent", {
        type: i === 0 ? "touchStart" : "touchMove",
        touchPoints: [{ x: x + (dx * i) / 5, y: y + (dy * i) / 5 }],
      });
    await client.send("Input.dispatchTouchEvent", {
      type: "touchEnd",
      touchPoints: [],
    });
  }
  await p.goto("/patients/" + sample.id);
  await expect(b("Visits")).toHaveAttribute("aria-pressed", "true");
  await swipe(".profile-grid section", -95);
  await expect(b("Details")).toHaveAttribute("aria-pressed", "true");
  await swipe(".profile-grid section", 95);
  await expect(b("Visits")).toHaveAttribute("aria-pressed", "true");
  await swipe(".profile-grid section", -30, 1);
  await expect(b("Visits")).toHaveAttribute("aria-pressed", "true");
  await b("More patient actions").click();
  const sheet = p.getByRole("dialog", { name: "Patient actions" });
  await expect(sheet).toBeVisible();
  expect(
    await sheet.evaluate((n) => [
      n.getBoundingClientRect().bottom,
      n.offsetWidth,
      getComputedStyle(n).animationName,
    ]),
  ).toEqual([640, 320, "none"]);
  await p.screenshot({
    animations: "disabled",
    path: "test-results/phone-sheet.png",
  });
  await swipe(".phone-sheet>header", 0, 90);
  await expect(sheet).toHaveCount(0);
  await b("More patient actions").click();
  await sheet.getByText("Manage consent").click();
  await p.getByLabel("SMS", { exact: true }).check();
  await swipe("dialog>header", 0, 90);
  await expect(p.getByLabel("SMS", { exact: true })).toBeChecked();
  await p.keyboard.press("Escape");
  await expect(p.getByRole("dialog")).toHaveCount(0);
  await p.goto("/patients");
  await swipe(".phone-directory .switch", -94);
  await expect(b("Archived")).toHaveAttribute("aria-pressed", "true");
  await swipe(".phone-directory .switch", 94);
  await expect(b("Active")).toHaveAttribute("aria-pressed", "true");
  await p.goto("/follow-ups");
  await p.getByRole("button", { name: /^Today/ }).click();
  await swipe(".mobile-return-filters", -90);
  await expect(p.getByRole("button", { name: /^Upcoming/ })).toHaveAttribute(
    "aria-pressed",
    "true",
  );
  await p.goto("/appointments");
  const dateButton = b("Go to date");
  await expect(dateButton).toBeVisible();
  const label = await dateButton.innerText();
  await swipe(".apt-day-strip", -90);
  await expect(dateButton).not.toHaveText(label);
  await swipe(".apt-day-strip", 90);
  await expect(dateButton).toHaveText(label);
  await client.detach();
});
test("invalid payment reveals the collapsed section and keeps entered data", async ({
  page: p,
}) => {
  const sample = await (
    await p.request.post("/api/patients", {
      headers,
      data: {
        name: "Payment Test " + Date.now(),
        phone: "9876552127",
        dob: "1994-04-01",
        gender: "Unspecified",
      },
    })
  ).json();
  await p.goto("/patients/" + sample.id + "?visit=1");
  const b = (name: string) =>
    p.getByRole("dialog").getByRole("button", { name, exact: true });
  const f = (name: string) => p.getByLabel(name, { exact: true });
  await f("Reason for visit *").fill("Payment test");
  await b("Payment details").click();
  await f("Total charge (₹)").fill("50.00");
  await f("Amount paid (₹)").fill("51.00");
  await b("Payment details").click();
  await b("Save visit").click();
  await expect(b("Payment details")).toHaveAttribute("aria-expanded", "true");
  await expect(f("Payment method")).toBeFocused();
  await f("Payment method").selectOption("UPI");
  await b("Payment details").click();
  await b("Save visit").click();
  await expect(p.getByRole("alert")).toContainText("cannot exceed");
  await expect(f("Amount paid (₹)")).toHaveValue("51.00");
  await f("Amount paid (₹)").fill("20.50");
  await p.setViewportSize({ width: 320, height: 400 });
  await expect(b("Save visit")).toBeInViewport({ ratio: 0.98 });
  await b("Save visit").click();
  await expect(p.getByRole("dialog")).toHaveCount(0);
  await p.getByRole("button", { name: "Payments", exact: true }).click();
  await expect(p.locator(".phone-bill")).toContainText("Balance ₹29.50");
  await expect(p.locator(".phone-totals")).toContainText("₹20.50");
  await p.getByRole("button", { name: "Edit payment" }).click();
  await expect(f("Amount paid (₹)")).toHaveValue("20.50");
  await expect(f("Reason for visit *")).toHaveValue("Payment test");
});
