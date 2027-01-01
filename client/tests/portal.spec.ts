import { test, expect } from "@playwright/test";

// Use a separate local server backed by test-db.ps1. Never target the clinic port.
test.use({
  baseURL: "http://127.0.0.1:18787",
  // The clinic's date format and time zone must be independent of the device.
  locale: "en-US",
  timezoneId: "America/Los_Angeles",
  viewport: { width: 1360, height: 880 },
  launchOptions: {
    args: [
      "--use-fake-device-for-media-stream",
      "--use-fake-ui-for-media-stream",
    ],
    executablePath: process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH,
  },
});
test("private clinic workflow on desktop and mobile", async ({
  page: p,
  request,
}) => {
  test.setTimeout(60000);
  p.setDefaultTimeout(5000);
  if (!process.env.DATABASE_URL?.includes("@127.0.0.1:55439/"))
    throw Error("Use test-db.ps1 env first");
  const errors: string[] = [];
  p.on("pageerror", (e) => errors.push(e.message));
  p.on("response", (r) => {
    if (r.status() >= 500) errors.push(new URL(r.url()).pathname);
  });
  const button = (name: string) => p.getByRole("button", { name, exact: true });
  const link = (name: string) => p.getByRole("link", { name, exact: true });
  const heading = (name: string) =>
    p.getByRole("heading", { name, exact: true });
  const snap = async (name: string) => {
    await p.waitForLoadState("networkidle");
    await p.screenshot({
      path: "test-results/" + name + ".png",
      fullPage: true,
    });
    expect(
      await p.evaluate(
        () => document.documentElement.scrollWidth <= window.innerWidth,
      ),
    ).toBe(true);
  };
  const field = (name: string) => p.getByLabel(name, { exact: true });
  const clinicDate = (days = 0) =>
    new Intl.DateTimeFormat("en-GB", { timeZone: "Asia/Kolkata" }).format(
      Date.now() + days * 86400000,
    );
  const email = "doctor@example.test",
    password = "QA-only! Test 50201";
  const patient = "Asha Sample";
  expect((await request.get("/api/patients")).status()).toBe(401);
  expect((await request.post("/api/setup", { data: {} })).status()).toBe(403);
  const setup = (await (await request.get("/api/session")).json()).setup;
  await p.goto("/");
  await expect(p.locator(".login input")).toHaveCount(2);
  await snap("desktop-auth");
  await field("Email ID").fill(email);
  await p.locator("input[name=password]").fill(password);
  await button(setup ? "Create account" : "Sign in").click();
  await expect(heading("Dashboard")).toBeVisible();
  await expect(p.locator(".metric")).toHaveCount(4);
  await expect(p.locator(".topbar .today")).toContainText(clinicDate());
  expect(
    (await (await p.request.get("/api/reminders")).json()).channels,
  ).toEqual({ sms: false, whatsapp: false });
  const profileLink = p.getByRole("navigation").getByRole("link", {
    name: "Profile",
    exact: true,
  });
  await expect(link("Settings")).toHaveCount(0);
  await profileLink.click();
  await expect(button("Logout")).toBeVisible();
  await expect(heading("Reminder delivery")).toHaveCount(0);
  const clinicName = p.getByRole("textbox", { name: /clinic name/i });
  const clinicTitle = p.locator(".topbar .clinic strong");
  const clinicLogo = p.locator(".topbar .clinic img");
  const logoFile = p.locator('input[type="file"][name="logo"]');
  const sampleImage = async (color: string) => {
    const png = await p.evaluate((fill) => {
      const canvas = document.createElement("canvas");
      canvas.width = canvas.height = 40;
      const ctx = canvas.getContext("2d")!;
      ctx.fillStyle = fill;
      ctx.fillRect(0, 0, 40, 40);
      ctx.fillStyle = "white";
      ctx.fillRect(16, 8, 8, 24);
      ctx.fillRect(8, 16, 24, 8);
      return canvas.toDataURL("image/png").split(",")[1];
    }, color);
    return {
      name: "sample.png",
      mimeType: "image/png",
      buffer: Buffer.from(png, "base64"),
    };
  };
  const uploadLogo = async (color: string) => {
    await logoFile.setInputFiles(await sampleImage(color));
    await button("Save profile").click();
    await expect(clinicLogo).toHaveAttribute("src", /^data:image\//);
  };
  const name =
    (await clinicName.inputValue()) === "Sample Family Clinic"
      ? "Sample Health Clinic"
      : "Sample Family Clinic";
  await clinicName.fill(name);
  await field("Clinic WhatsApp number").fill("9123456789");
  await uploadLogo("#086b58");
  await expect(clinicTitle).toHaveText(name);
  await p.reload();
  await expect(clinicName).toHaveValue(name);
  await expect(field("Clinic WhatsApp number")).toHaveValue("+919123456789");
  await expect(clinicTitle).toHaveText(name);
  await expect(clinicLogo).toHaveAttribute("src", /^data:image\//);
  await expect(clinicLogo).toBeVisible();
  const firstLogo = await clinicLogo.getAttribute("src");
  await snap("clinic-profile");
  await p.setViewportSize({ width: 390, height: 844 });
  await expect(clinicTitle).toBeVisible();
  await expect(clinicLogo).toBeVisible();
  await snap("mobile-clinic-profile");
  await uploadLogo("#485699");
  await expect(clinicLogo).not.toHaveAttribute("src", firstLogo!);
  const replacement = await clinicLogo.getAttribute("src");
  await p.reload();
  await expect(clinicLogo).toHaveAttribute("src", replacement!);
  await button("Remove logo").click();
  await button("Save profile").click();
  await expect(clinicLogo).toHaveAttribute("src", "/niva.svg");
  await p.reload();
  await expect(clinicLogo).toHaveAttribute("src", "/niva.svg");
  await expect(clinicTitle).toHaveText(name);
  await p.setViewportSize({ width: 1360, height: 880 });
  await link("Dashboard").click();
  await profileLink.click();
  await expect(clinicName).toHaveValue(name);
  await p.locator("input[name=newPassword]").fill(password);
  await p.locator("input[name=password]").fill(password);
  await button("Change password").click();
  await expect(p.getByText("Password updated")).toBeVisible();
  await p.locator(".topbar").getByText("Add patient").click();
  await field("Full name *").fill(patient);
  const mobile = field("Mobile number *");
  const prefix = p.locator(".phone-prefix");
  await expect(prefix).toBeVisible();
  await expect(prefix).toHaveText("+91");
  await expect(mobile).toHaveValue("");
  await mobile.pressSequentially("912345678");
  await expect(mobile).not.toHaveJSProperty("validationMessage", "");
  await mobile.pressSequentially("9");
  await expect(mobile).toHaveValue("9123456789");
  await expect(mobile).toHaveJSProperty("validationMessage", "");
  for (const number of ["+91 90000 00000", "919000000000", "9000000000"]) {
    await mobile.fill(number);
    await expect(mobile).toHaveValue("9000000000");
  }
  const dob = field("Date of birth *");
  await expect(dob).toHaveAttribute("placeholder", "DD/MM/YYYY");
  const calendar = p.locator('.date-control input[type="date"]');
  await calendar.fill("1999-04-07");
  await expect(dob).toHaveValue("07/04/1999");
  for (const invalid of ["29/02/2001", "31/04/2000", clinicDate(1)]) {
    await dob.fill(invalid);
    await expect(dob).not.toHaveJSProperty("validationMessage", "");
  }
  await dob.clear();
  await dob.pressSequentially("29022000");
  await expect(dob).toHaveValue("29/02/2000");
  await expect(calendar).toHaveValue("2000-02-29");
  await expect(dob).toHaveJSProperty("validationMessage", "");
  await dob.fill("12/04/1990");
  await p.getByLabel("Gender").selectOption("Female");
  const photoFile = p.locator('input[type="file"][name="photo"]');
  const preview = p.locator(".photo-preview img");
  const avatar = p.locator(".profile .avatar img");
  const expectSimpleForm = async () => {
    await expect(heading("Medical history")).toHaveCount(0);
    await expect(heading("Reminder consent")).toHaveCount(0);
    await expect(field("Allergies")).toHaveCount(0);
    await expect(field("WhatsApp")).toHaveCount(0);
    await expect(field("SMS")).toHaveCount(0);
  };
  await expectSimpleForm();
  await photoFile.setInputFiles(await sampleImage("#5462ac"));
  await expect(preview).toBeVisible();
  await snap("patient-registration");
  await p.setViewportSize({ width: 390, height: 844 });
  await snap("mobile-registration");
  await p.setViewportSize({ width: 1360, height: 880 });
  await button("Register patient").click();
  await expect(heading(patient)).toBeVisible();
  const url = p.url();
  const path = "/api" + new URL(url).pathname;
  const readPatient = async () =>
    (await (await p.request.get(path)).json()).patient;
  const profile = await readPatient();
  expect(profile).toMatchObject({
    phone: "+919000000000",
    dob: "1990-04-12",
    hasPhoto: true,
    smsConsent: false,
    whatsappConsent: false,
  });
  const photoPath = path + "/photo";
  expect((await request.get(photoPath)).status()).toBe(401);
  const savedPhoto = async () => {
    const photo = await p.request.get(photoPath);
    expect(photo.status()).toBe(200);
    expect(photo.headers()["content-type"]).toContain("image/jpeg");
    expect(photo.headers()["cache-control"]).toContain("no-store");
    return photo.body();
  };
  const originalPhoto = await savedPhoto();
  await p.reload();
  await expect(avatar).toBeVisible();
  await expect
    .poll(() => avatar.evaluate((img: HTMLImageElement) => img.naturalWidth))
    .toBeGreaterThan(0);
  await expect(p.getByText("Born").locator("..")).toContainText("12/04/1990");
  // Simulate an existing record with historical fields from an older portal.
  const { id, number, createdAt, visitCount, lastVisit, hasPhoto, ...fields } =
    profile;
  const seeded = await p.request.put(path, {
    headers: { "X-Niva": "1" },
    data: {
      ...fields,
      allergies: "Sample allergy",
      conditions: "Synthetic history",
      treatments: "Synthetic treatment",
    },
  });
  expect(seeded.ok()).toBe(true);
  await p.reload();
  await expect(heading(patient)).toBeVisible();
  await expect(heading("Medical history")).toHaveCount(0);
  await expect(button("Edit history")).toHaveCount(0);
  await button("Manage consent").click();
  await field("WhatsApp").check();
  await field("SMS").check();
  await button("Save consent").click();
  await expect(p.getByRole("dialog")).toHaveCount(0);
  for (const reason of ["Sample visit", "Sample review"]) {
    await button("Record visit").click();
    await expect(p.getByRole("dialog")).toContainText("Sample allergy");
    const visit = field("Visit date *");
    await expect(visit).toHaveValue(clinicDate());
    if (reason === "Sample visit") {
      await visit.fill("11/04/1990");
      await expect(visit).not.toHaveJSProperty("validationMessage", "");
      await visit.fill("05/06/2021");
    }
    await field("Reason for visit *").fill(reason);
    await expect(p.getByRole("button", { name: /^Dictate / })).toHaveCount(4);
    await expect(button("Dictate Visit date")).toHaveCount(0);
    await expect(button("Dictate Total charge (₹)")).toHaveCount(0);
    await expect(field("Dictation field")).toHaveCount(0);
    await field("Total charge (₹)").fill("450.50");
    const returnDate = field("Follow-up date");
    await expect(returnDate).toHaveValue("");
    if (reason === "Sample review") {
      await returnDate.fill(clinicDate(-1));
      await expect(returnDate).not.toHaveJSProperty("validationMessage", "");
      await returnDate.fill(clinicDate(7));
    }
    if (reason === "Sample visit") {
      await snap("visit-mic");
      let release!: () => void;
      const hold = new Promise<void>((resolve) => {
        release = resolve;
      });
      let requests = 0;
      if (await field("Dictation mode").isEnabled())
        await field("Dictation mode").selectOption("clinic");
      await p.route("**/api/transcribe?*", async (route) => {
        const first = ++requests === 1;
        if (first) await hold;
        await route.fulfill({
          json: { text: first ? "Voice treatment" : "Voice notes" },
        });
      });
      await button("Dictate Treatment and medicines").click();
      await expect(button("Dictate Clinical notes")).toBeDisabled();
      await p.waitForTimeout(700);
      await button("Stop recording").click();
      await expect.poll(() => requests).toBe(1);
      await button("Dictate Clinical notes").click();
      await p.waitForTimeout(700);
      await button("Stop recording").click();
      await expect(p.getByText("Waiting to transcribe…")).toBeVisible();
      expect(requests).toBe(1);
      await expect(button("Save visit")).toBeDisabled();
      await field("Advice and precautions").focus();
      release();
      await expect(field("Treatment and medicines")).toHaveValue(
        "Voice treatment",
      );
      await expect(field("Clinical notes")).toHaveValue("Voice notes");
      await expect(field("Advice and precautions")).toBeFocused();
      await expect(button("Save visit")).toBeEnabled();
      await field("Clinical notes").fill("");
      await p.unroute("**/api/transcribe?*");
    }
    await expect(field("Diagnosis")).toHaveCount(0);
    await field("Advice and precautions").fill("Test precautions");
    await field("Treatment and medicines").fill("Test treatment");
    await button("Save visit").click();
    await expect(heading(reason)).toBeVisible();
  }
  await expect(p.locator(".visit summary small")).toHaveText([
    clinicDate(),
    "05/06/2021",
  ]);
  await expect(p.locator(".visit").first()).toContainText("₹450.50");
  await expect(p.locator(".visit").first()).toContainText(clinicDate(7));
  await link("Follow-ups").click();
  const returnRow = p
    .locator(".return-visit")
    .filter({ hasText: clinicDate(7) })
    .filter({ hasText: "NV-" + profile.number });
  const chat = returnRow.getByRole("link", {
    name: "Open WhatsApp chat with " + patient,
  });
  await expect(chat).toBeVisible();
  const draft = new URL((await chat.getAttribute("href"))!);
  expect(draft.origin + draft.pathname).toBe("https://wa.me/919000000000");
  expect(draft.searchParams.get("text")).toContain(clinicDate(7));
  expect(draft.searchParams.get("text")).toContain("+919123456789");
  await snap("return-visits");
  await p.goto(url);
  await button("Schedule reminder").click();
  const followUp = field("Follow-up date");
  const sendDate = field("Send date (IST)");
  const sendTime = field("Send time (IST)");
  await expect(followUp).toHaveValue(clinicDate(2));
  await expect(sendDate).toHaveValue(clinicDate(1));
  await sendDate.fill(clinicDate(3));
  await expect(sendDate).not.toHaveJSProperty("validationMessage", "");
  await followUp.fill(clinicDate(4));
  await expect(sendDate).toHaveJSProperty("validationMessage", "");
  await sendTime.fill("00:10");
  await p
    .getByRole("dialog")
    .getByRole("button", { name: "Schedule reminder" })
    .click();
  await expect(button("Reschedule")).toBeVisible();
  await expect(p.locator(".reminder-info strong")).toContainText(clinicDate(3));
  await button("Reschedule").click();
  await expect(followUp).toHaveValue(clinicDate(4));
  await expect(sendDate).toHaveValue(clinicDate(3));
  await expect(sendTime).toHaveValue("00:10");
  await followUp.fill(clinicDate(5));
  await p
    .getByRole("dialog")
    .getByRole("button", { name: "Reschedule" })
    .click();
  await expect(p.getByRole("dialog")).toHaveCount(0);
  await expect(p.locator(".reminder-info small")).toContainText(clinicDate(5));
  await button("Schedule reminder").click();
  await button("SMS").click();
  await p
    .getByRole("dialog")
    .getByRole("button", { name: "Schedule reminder" })
    .click();
  await expect(button("Reschedule")).toHaveCount(2);
  await snap("patient");
  await link("Edit").click();
  await expect(prefix).toHaveText("+91");
  await expectSimpleForm();
  await expect(preview).toBeVisible();
  await expect(mobile).toHaveValue("9000000000");
  await mobile.fill("+91 90000 00000");
  await expect(mobile).toHaveValue("9000000000");
  await expect(dob).toHaveValue("12/04/1990");
  await field("Address").fill("Sample City");
  await button("Save changes").click();
  await expect(heading(patient)).toBeVisible();
  expect(await readPatient()).toMatchObject({
    conditions: "Synthetic history",
    allergies: "Sample allergy",
    treatments: "Synthetic treatment",
    smsConsent: true,
    whatsappConsent: true,
    hasPhoto: true,
  });
  expect(await savedPhoto()).toEqual(originalPhoto);
  await button("Manage consent").click();
  await expect(field("WhatsApp")).toBeChecked();
  await expect(field("SMS")).toBeChecked();
  await field("WhatsApp").uncheck();
  await button("Save consent").click();
  await expect(p.getByText("cancelled", { exact: true })).toBeVisible();
  await expect(button("Reschedule")).toHaveCount(1);
  await link("Edit").click();
  await expect(preview).toBeVisible();
  const originalSrc = await preview.getAttribute("src");
  await photoFile.setInputFiles(await sampleImage("#973748"));
  await expect(preview).not.toHaveAttribute("src", originalSrc!);
  await button("Save changes").click();
  await expect(heading(patient)).toBeVisible();
  const replacedPhoto = await savedPhoto();
  expect(replacedPhoto).not.toEqual(originalPhoto);
  await link("Dashboard").click();
  for (const period of ["Today", "30 days", "7 days"]) {
    await button(period).click();
    await expect(p.locator(".day")).toHaveCount(
      period === "Today" ? 1 : period === "30 days" ? 30 : 7,
    );
  }
  await snap("dashboard");
  await link("Patients").click();
  await field("Search patients").fill("NV-" + profile.number);
  await expect(p.locator('td[data-label="Last visit"]').first()).toHaveText(
    clinicDate(),
  );
  await expect(p.getByText(patient, { exact: true }).first()).toBeVisible();
  await p.getByText(patient, { exact: true }).first().click();
  await expect(p).toHaveURL(url);
  await expect(button("Archive")).toHaveCount(0);
  const code = (n: number) => "NV-" + String(n).padStart(4, "0");
  const deletion = p.getByRole("dialog", {
    name: "Delete patient?",
    exact: true,
  });
  const confirmDeletion = deletion.getByRole("button", {
    name: "Delete patient",
    exact: true,
  });
  const confirmID = deletion.getByRole("textbox");
  const checkDeletion = async (record: { name: string; number: number }) => {
    await button("Delete patient").click();
    await expect(deletion).toContainText(record.name);
    await expect(deletion).toContainText(code(record.number));
    await expect(deletion).toContainText("cannot be undone");
    await expect(confirmID).toHaveValue("");
    await expect(confirmDeletion).toBeDisabled();
    await confirmID.fill(code(record.number) + "0");
    await expect(confirmDeletion).toBeDisabled();
    await confirmID.fill(code(record.number).toLowerCase());
    await expect(confirmDeletion).toBeDisabled();
    await confirmID.fill(code(record.number));
    await expect(confirmDeletion).toBeEnabled();
  };
  const verifyGone = async (record: { id: string; number: number }) => {
    await expect(p).toHaveURL(/\/patients$/);
    await p.reload();
    await field("Search patients").fill(code(record.number));
    await expect(heading("No matches")).toBeVisible();
    await button("Archived").click();
    await expect(heading("No matches")).toBeVisible();
    expect((await p.request.get("/api/patients/" + record.id)).status()).toBe(
      404,
    );
  };
  await checkDeletion(profile);
  await expect(deletion).toContainText("2 visits");
  await button("Keep patient").click();
  expect((await readPatient()).visitCount).toBe(2);
  // Cancel the existing SMS reminder before scheduling a new one for this date on mobile.
  await button("Cancel").click();
  await button("Cancel reminder").click();
  await expect(button("Reschedule")).toHaveCount(0);

  // An old archived record remains accessible for restoration or permanent removal.
  const auth = { "X-Niva": "1" };
  const legacy = await p.request.post("/api/patients", {
    headers: auth,
    data: {
      name: "Desktop deletion " + Date.now(),
      phone: "9111100011",
      dob: "1993-02-03",
      gender: "Unspecified",
      archived: true,
    },
  });
  expect(legacy.status()).toBe(201);
  const sample = await legacy.json();
  const samplePath = "/api/patients/" + sample.id;
  await p.goto("/patients");
  await button("Archived").click();
  await field("Search patients").fill(code(sample.number));
  await p.getByText(sample.name, { exact: true }).first().click();
  await expect(button("Restore")).toBeVisible();
  await checkDeletion(sample);
  await p.keyboard.press("Escape");
  await button("Restore").click();
  await button("Restore profile").click();
  await expect(button("Record visit")).toBeVisible();
  await checkDeletion(sample);
  await expect(deletion).toContainText("0 visits");
  // A second device adds a visit while the confirmation is open.
  expect(
    (
      await p.request.post(samplePath + "/visits", {
        headers: auth,
        data: { visitedOn: "2022-01-01", complaint: "Newly saved visit" },
      })
    ).status(),
  ).toBe(201);
  const rejected = p.waitForResponse(
    (r) =>
      r.request().method() === "DELETE" &&
      new URL(r.url()).pathname === samplePath,
  );
  await confirmDeletion.click();
  expect((await rejected).status()).toBe(409);
  await expect(deletion.getByRole("alert")).toBeVisible();
  await expect(confirmDeletion).toBeDisabled();
  await button("Keep patient").click();
  await p.reload();
  await expect(heading("Newly saved visit")).toBeVisible();
  await checkDeletion(sample);
  await expect(deletion).toContainText("1 visit");
  await snap("desktop-delete-patient");
  await confirmDeletion.click();
  await verifyGone(sample);
  expect((await readPatient()).visitCount).toBe(2);
  await expect(button("Sign out")).toHaveCount(0);
  await expect(button("Logout")).toHaveCount(0);
  await profileLink.click();
  await button("Logout").click();
  await expect(heading("Welcome back")).toBeVisible();
  await expect(p.locator(".login input")).toHaveCount(2);
  expect((await p.request.get(path)).status()).toBe(401);
  await p.setViewportSize({ width: 390, height: 844 });
  await snap("mobile-login");
  await field("Email ID").fill(email);
  await p.locator("input[name=password]").fill("wrong-password");
  await button("Sign in").click();
  await expect(p.getByRole("alert")).toBeVisible();
  await p.locator("input[name=password]").fill(password);
  await button("Sign in").click();
  await expect(heading("Dashboard")).toBeVisible();
  await expect(clinicTitle).toHaveText(name);
  await snap("mobile-dashboard");
  await button("30 days").click();
  await expect(p.locator(".day")).toHaveCount(30);
  await expect(p.locator(".day small:visible").first()).toHaveText(
    clinicDate(-29),
  );
  await expect(p.locator(".day small:visible").last()).toHaveText(clinicDate());
  await snap("mobile-month");
  await p.goto(url);
  await button("Details").click();
  await expect(p.getByText("Sample City")).toBeVisible();
  await button("Visits").click();
  await expect(p.locator(".visit")).toHaveCount(2);
  await expect(heading("Medical history")).toHaveCount(0);
  await expect(button("Edit history")).toHaveCount(0);
  await expect(avatar).toBeVisible();
  expect(await savedPhoto()).toEqual(replacedPhoto);
  await snap("mobile-profile");
  await button("More patient actions").click();
  await link("Edit").click();
  await button("Remove photo").click();
  await expect(preview).toHaveCount(0);
  await button("Save changes").click();
  await expect(heading(patient)).toBeVisible();
  await p.reload();
  await expect(heading(patient)).toBeVisible();
  await expect(avatar).toHaveCount(0);
  expect((await readPatient()).hasPhoto).toBe(false);
  expect((await p.request.get(photoPath)).status()).toBe(404);
  await link("Follow-ups").click();
  await expect(heading("Follow-ups")).toBeVisible();
  await p.getByRole("button", { name: /Upcoming/ }).click();
  await expect(chat).toHaveAttribute("href", "https://wa.me/919000000000");
  await snap("mobile-reminders");
  await button("Schedule reminder").click();
  await field("Find patient").fill(code(profile.number));
  await p
    .getByRole("dialog")
    .locator(".line-item")
    .filter({ hasText: code(profile.number) })
    .click();
  await expect(followUp).toHaveValue(clinicDate(2));
  await expect(sendDate).toHaveValue(clinicDate(1));
  await snap("mobile-schedule");
  await p
    .getByRole("dialog")
    .getByRole("button", { name: "Schedule reminder" })
    .click();
  await expect(button("Reschedule").first()).toBeVisible();
  await button("Cancel").first().click();
  await button("Cancel reminder").click();
  await expect(p.getByRole("dialog")).toHaveCount(0);
  await p.goto(url);
  const removeVisit = async () => {
    await p
      .locator(".visit")
      .first()
      .getByRole("button", { name: "More visit actions" })
      .click();
    await button("Delete visit").click();
  };
  await removeVisit();
  await expect(p.getByRole("dialog")).toContainText(
    "reports, revisions and payments",
  );
  await button("Keep visit").click();
  await expect(p.locator(".visit")).toHaveCount(2);
  await removeVisit();
  await p
    .getByRole("dialog")
    .getByRole("button", { name: "Delete visit" })
    .click();
  await expect(p.locator(".visit")).toHaveCount(1);
  await p.reload();
  await expect(heading("Sample visit")).toBeVisible();
  await expect(heading("Sample review")).toHaveCount(0);
  expect(await readPatient()).toMatchObject({
    visitCount: 1,
    lastVisit: "2021-06-05",
  });
  const draftPath = path + "/draft";
  const savedDraft = await p.request.put(draftPath, {
    headers: auth,
    data: { version: 0, fields: { complaint: "Incomplete note" } },
  });
  expect(savedDraft.ok()).toBeTruthy();
  await p.reload();
  await expect(button("Resume draft")).toBeVisible();
  await button("More patient actions").click();
  await expect(button("Archive")).toHaveCount(0);
  await checkDeletion(profile);
  await expect(deletion).toContainText("Consultation draft");
  await button("Keep patient").click();
  await p.setViewportSize({ width: 320, height: 568 });
  await button("More patient actions").click();
  await checkDeletion(profile);
  await snap("mobile-delete-patient");
  expect(
    await deletion.evaluate((d) => d.scrollWidth <= d.clientWidth + 1),
  ).toBeTruthy();
  await confirmDeletion.click();
  await verifyGone(profile);
  expect((await p.request.get(draftPath)).status()).toBe(404);
  await expect(button("Sign out")).toHaveCount(0);
  await expect(button("Logout")).toHaveCount(0);
  await profileLink.click();
  await button("Logout").click();
  await expect(heading("Welcome back")).toBeVisible();
  expect((await p.request.get(path)).status()).toBe(401);
  expect(errors).toEqual([]);
});
