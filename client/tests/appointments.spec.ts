import { test, expect } from "@playwright/test";

test.use({
  baseURL: "http://127.0.0.1:18787",
  timezoneId: "America/Los_Angeles",
  viewport: { width: 1360, height: 880 },
  launchOptions: {
    executablePath: process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH,
  },
});

test("availability, appointments, queue, public bookings and slot contention", async ({
  page: p,
  request,
  browser,
}) => {
  test.setTimeout(60000);
  p.setDefaultTimeout(6000);
  if (!process.env.DATABASE_URL?.includes("@127.0.0.1:55439/"))
    throw Error("Use test-db.ps1 env first");
  const errors: string[] = [];
  p.on("pageerror", (e) => errors.push(e.message));
  const post = { headers: { "X-Niva": "1" } };
  const setup = (await (await p.request.get("/api/session")).json()).setup;
  const login = await p.request.post("/api/" + (setup ? "setup" : "login"), {
    ...post,
    data: { email: "doctor@example.test", password: "QA-only! Test 50201" },
  });
  expect(login.ok()).toBeTruthy();
  expect((await request.get("/api/appointments/settings")).status()).toBe(401);
  const name = "Sam Booking " + Date.now().toString().slice(-6);
  const patient = await (
    await p.request.post("/api/patients", {
      ...post,
      data: {
        name,
        gender: "Unspecified",
        dob: "1990-05-06",
        phone: "9070112233",
      },
    })
  ).json();
  expect(patient.id).toBeTruthy();
  const day = (n: number) =>
    new Date(Date.now() + 19800000 + 86400000 * n).toISOString().slice(0, 10);
  const display = (v: string) => v.split("-").reverse().join("/");
  const booked = (
    await (
      await p.request.get("/api/appointments?from=" + day(1) + "&to=" + day(58))
    ).json()
  ).appointments;
  const taken = new Set(booked.map((a: { date: string }) => a.date));
  let offset = 3;
  while (offset < 56 && (taken.has(day(offset)) || taken.has(day(offset + 1))))
    offset += 2;
  const target = day(offset),
    blocked = day(offset + 1);
  const button = (name: string) => p.getByRole("button", { name, exact: true });
  const field = (name: string) => p.getByLabel(name, { exact: true });
  const row = () => p.locator(".apt-row").filter({ hasText: name });
  const snap = async (title: string) => {
    expect(
      await p.evaluate(
        () => document.documentElement.scrollWidth <= innerWidth,
      ),
    ).toBe(true);
    await p.screenshot({
      path: "test-results/" + title + ".png",
      fullPage: true,
    });
  };
  await p.goto("/appointments");
  await button("Availability").click();
  await field("Consultation (minutes)").fill("20");
  const weekday = new Date(target + "T00:00:00Z").toLocaleString("en-US", {
    weekday: "long",
    timeZone: "UTC",
  });
  await field(weekday).check();
  await field(weekday + " opens").fill("09:00");
  await field(weekday + " closes").fill("17:00");
  const doctor = field(weekday + " custom doctor hours");
  if (!(await doctor.isVisible()))
    await p.locator(".doctor-hours summary").click();
  await doctor.check();
  await field(weekday + " doctor starts").fill("09:00");
  await field(weekday + " doctor ends").fill("16:00");
  if (!(await button("Remove " + display(blocked)).count())) {
    await field("Holiday or unavailable date").fill(display(blocked));
    await button("Block date").click();
  }
  await field("Allow patient self-booking").check();
  await button("Save availability").click();
  await expect(p.getByRole("dialog")).toHaveCount(0);
  await button("Availability").click();
  const url = await field("Patient booking link").inputValue();
  expect(url).toContain("/book/");
  await snap("appointments-hours");
  await p.keyboard.press("Escape");
  await button("Booking link").click();
  await expect(field("Patient booking link")).toHaveValue(url);
  await p.keyboard.press("Escape");
  await p.goto("/appointments?patient=" + patient.id);
  await field("Appointment date").fill(display(blocked));
  await expect(
    p.getByText("No times available.", { exact: false }),
  ).toBeVisible();
  await field("Appointment date").fill(display(target));
  const times = p.locator(".apt-slots button");
  await expect(times).toHaveCount(21);
  await times.first().click();
  await field("Reason for appointment").fill("Sample appointment");
  await button("Confirm booking").click();
  await expect(
    p.getByRole("heading", { name: "Appointment confirmed" }),
  ).toBeVisible();
  await expect(
    p.getByText(/Automatic WhatsApp confirmation is off|No automated message/),
  ).toBeVisible();
  await button("Done").click();
  await expect(row()).toContainText("Scheduled");
  const original = (
    await (
      await p.request.get("/api/appointments?from=" + target + "&to=" + target)
    ).json()
  ).appointments.find(
    (value: { patientId: string }) => value.patientId === patient.id,
  );
  expect(original.status).toBe("scheduled");
  await button("Month").click();
  await expect(p.locator(".apt-month button")).toHaveCount(
    new Date(
      Date.UTC(+target.slice(0, 4), +target.slice(5, 7), 0),
    ).getUTCDate(),
  );
  await snap("appointments-month");
  await p.setViewportSize({ width: 320, height: 740 });
  await snap("appointments-mobile-month");
  await button("Week").click();
  await expect(p.locator(".apt-week button")).toHaveCount(7);
  await p.setViewportSize({ width: 360, height: 760 });
  await snap("appointments-mobile");
  await row().click();
  await button("Reschedule").click();
  await button("Afternoon").click();
  await expect(times.first()).toHaveText("12:00 pm");
  await expect(times).toHaveCount(6);
  await p.getByRole("button", { name: /Show more times/ }).click();
  await expect(times).toHaveCount(12);
  await button("Morning").click();
  await times.nth(1).click();
  await button("Save changes").click();
  await button("Done").click();
  await expect(row()).toContainText("9:20 am");
  expect(
    (
      await p.request.patch("/api/appointments/" + original.id, {
        ...post,
        data: { version: original.version, status: "cancelled" },
      })
    ).status(),
  ).toBe(409);
  await row().click();
  await button("Cancel appointment").click();
  await button("Confirm cancellation").click();
  await expect(row()).toContainText("Cancelled");
  await button("Walk-in").click();
  await expect(field("Find patient")).toBeVisible();
  await p.keyboard.press("Escape");
  await p.goto("/appointments?walkin=1");
  await expect(
    p.getByRole("dialog").getByRole("link", { name: "Register new patient" }),
  ).toHaveAttribute("href", "/patients/new?walkin=1");
  await field("Find patient").fill(name);
  await p.getByRole("dialog").getByText(name, { exact: true }).click();
  await button("Add to queue").click();
  await button("Done").click();
  await expect(row()).toContainText("Waiting");
  const duplicate = await p.request.post("/api/appointments", {
    ...post,
    data: { patientId: patient.id, walkIn: true },
  });
  expect(duplicate.status()).toBe(409);
  for (const status of ["checked_in", "completed"]) {
    if (status === "completed") {
      const quick = p.locator(`.apt-row:has-text("${name}") + .apt-quick`);
      await quick.getByRole("button", { name: "Start consultation" }).click();
      await expect(
        p.getByRole("dialog").getByText("Record visit", { exact: true }),
      ).toBeVisible();
      await expect(p).toHaveURL("/patients/" + patient.id);
      await p.goto("/appointments");
      await expect(row().locator(".apt-in_consultation")).toBeVisible();
      await expect(
        quick.getByRole("button", { name: "Open consultation" }),
      ).toBeVisible();
    }
    await row().click();
    await field("Appointment status").selectOption(status);
    await button("Save status").click();
    await expect(row().locator(".apt-" + status)).toBeVisible();
  }
  const guest = await browser.newPage({
    viewport: { width: 360, height: 740 },
  });
  await guest.goto(url);
  await guest
    .getByLabel("Appointment date", { exact: true })
    .fill(display(target));
  await guest.locator(".apt-slots button").first().click();
  await guest.getByLabel("Full name").fill("Guest");
  await guest.getByLabel("Mobile number").fill("9070112233");
  expect(
    await guest.evaluate(
      () => document.documentElement.scrollWidth <= innerWidth,
    ),
  ).toBe(true);
  await guest.getByRole("button", { name: "Confirm booking" }).click();
  await expect(guest.getByText("Appointment confirmed")).toBeVisible();
  await guest.close();
  const calendar = await (
    await p.request.get("/api/appointments?from=" + target + "&to=" + target)
  ).json();
  expect(
    calendar.appointments.some(
      (a: { name: string; patientId: string }) =>
        a.name === "Guest" && !a.patientId,
    ),
  ).toBe(true);
  const online = calendar.appointments.find(
    (a: { name: string }) => a.name === "Guest",
  );
  await p.goto("/appointments?date=" + target + "&appointment=" + online.id);
  await button("Link patient").click();
  await field("Find patient").fill(name);
  await p.getByRole("dialog").getByText(name, { exact: true }).click();
  await button("Confirm link").click();
  await expect(p.getByRole("dialog")).toHaveCount(0);
  await expect(
    p
      .locator(".apt-row")
      .filter({ hasText: name })
      .filter({ hasText: "Scheduled" }),
  ).toHaveCount(1);
  const endpoint = url.replace("/book/", "/api/book/");
  const options = await (
    await request.get(endpoint + "?date=" + target)
  ).json();
  expect(options.slots).not.toContain("09:00");
  const race = await Promise.all(
    ["9870000001", "9870000002"].map((phone) =>
      request.post(endpoint, {
        ...post,
        data: { phone, name: "Guest", date: target, time: options.slots[0] },
      }),
    ),
  );
  expect(race.map((r) => r.status()).sort()).toEqual([200, 409]);
  await button("More appointment options").click();
  await button("Availability").click();
  await field("Holiday or unavailable date").fill(display(target));
  await button("Block date").click();
  await button("Save availability").click();
  await expect(p.getByRole("dialog").getByRole("alert")).toContainText(
    display(target),
  );
  await button("Remove " + display(target)).click();
  await field("Allow patient self-booking").uncheck();
  await button("Save availability").click();
  await expect(p.getByRole("dialog")).toHaveCount(0);
  expect((await request.get(endpoint + "?date=" + target)).status()).toBe(404);
  expect(errors).toEqual([]);
});
