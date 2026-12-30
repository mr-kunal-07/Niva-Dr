import { chromium } from "playwright";
import { mkdir, readFile, writeFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

// Run only against test-db.ps1 on the dedicated QA port. Never record a
// production session. Replay read-only sample data so later QA writes do
// not introduce false visual differences between builds.
const mode = process.argv[2] || "compare";
if (!["record", "compare"].includes(mode))
  throw Error("Expected record or compare");
if (!process.env.DATABASE_URL?.includes("@127.0.0.1:55439/"))
  throw Error("Use test-db.ps1 env for the QA cluster first");
const root = fileURLToPath(
  new URL("../test-results/desktop-check/", import.meta.url),
);
const dir = path.join(root, mode);
await mkdir(dir, { recursive: true });
const baseline = path.join(root, "record");
const file = path.join(baseline, "sample.json");
const record = mode === "record";
const fixture = record
  ? { now: Date.now(), responses: {} }
  : JSON.parse(await readFile(file, "utf8"));
const baseURL = "http://127.0.0.1:18787";
const browser = await chromium.launch({
  executablePath: process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH,
});
try {
  const p = await browser.newPage({
    baseURL,
    locale: "en-US",
    timezoneId: "Asia/Kolkata",
    viewport: { width: 1360, height: 880 },
    deviceScaleFactor: 1,
    reducedMotion: "reduce",
    serviceWorkers: "block",
  });
  p.setDefaultTimeout(5000);
  await p.clock.setFixedTime(fixture.now);
  const failures = [];
  p.on("pageerror", (err) => failures.push(err.message));
  await p.route("**/api/**", async (route) => {
    const req = route.request();
    const { pathname, search } = new URL(req.url());
    if (req.method() !== "GET") {
      failures.push("Unexpected write " + pathname);
      return route.abort();
    }
    if (pathname === "/api/session") return route.continue();
    const key = pathname + search;
    if (!record && fixture.responses[key])
      return route.fulfill(fixture.responses[key]);
    const res = await route.fetch();
    if (!res.ok()) failures.push(pathname + " " + res.status());
    // Never store headers, cookies or credentials.
    if (record)
      fixture.responses[key] = {
        contentType: res.headers()["content-type"],
        body: (await res.body()).toString("base64"),
      };
    return route.fulfill({ response: res });
  });
  if (!record)
    for (const r of Object.values(fixture.responses))
      r.body = Buffer.from(r.body, "base64");
  const goto = async (url) => p.goto(url, { waitUntil: "networkidle" });
  const button = (name) => p.getByRole("button", { name, exact: true });
  const shots = [];
  async function snap(name) {
    await p.mouse.move(0, 0);
    await p.waitForFunction(() => !document.querySelector(".skeleton"));
    await p.evaluate(async () => {
      await document.fonts.ready;
      await Promise.all(
        Array.from(document.images).map((i) => i.decode().catch(() => {})),
      );
      await new Promise((resolve) =>
        requestAnimationFrame(() => requestAnimationFrame(resolve)),
      );
    });
    const out = await p.screenshot({
      path: path.join(dir, name + ".png"),
      fullPage: true,
      animations: "disabled",
      caret: "hide",
    });
    shots.push(name);
    if (!record) {
      const expected = await readFile(path.join(baseline, name + ".png"));
      if (!out.equals(expected)) {
        const message = await p.evaluate(
          async ([a, b]) => {
            async function image(data) {
              const img = new Image();
              img.src = "data:image/png;base64," + data;
              await img.decode();
              const c = document.createElement("canvas");
              c.width = img.width;
              c.height = img.height;
              const ctx = c.getContext("2d");
              ctx.drawImage(img, 0, 0);
              return [
                c.width,
                c.height,
                new Uint32Array(
                  ctx.getImageData(0, 0, img.width, img.height).data.buffer,
                ),
              ];
            }
            const [w, h, v] = await image(a);
            const [W, H, V] = await image(b);
            if (w !== W || h !== H) return w + "x" + h + " vs " + W + "x" + H;
            let cnt = 0,
              minX = w,
              minY = h,
              maxX = 0,
              maxY = 0;
            for (let i = 0; i < v.length; i++)
              if (v[i] !== V[i]) {
                const x = i % w,
                  y = Math.floor(i / w);
                cnt++;
                minX = Math.min(minX, x);
                minY = Math.min(minY, y);
                maxX = Math.max(maxX, x);
                maxY = Math.max(maxY, y);
              }
            return cnt
              ? cnt +
                  " changed pixels, from (" +
                  minX +
                  "," +
                  minY +
                  ") to (" +
                  maxX +
                  "," +
                  maxY +
                  ")"
              : "";
          },
          [expected.toString("base64"), out.toString("base64")],
        );
        if (message) failures.push(name + ": " + message);
      }
    }
  }
  async function dialog(name, locator) {
    await locator.click();
    await p.locator("dialog[open]").waitFor();
    await p.waitForLoadState("networkidle");
    await snap(name);
    await p.keyboard.press("Escape");
    await p.locator("dialog[open]").waitFor({ state: "detached" });
  }
  await goto("/");
  await p.locator(".login").waitFor();
  await snap("login");
  const login = await p.request.post("/api/login", {
    headers: { "X-Niva": "1" },
    data: { email: "doctor@example.test", password: "QA-only! Test 50201" },
  });
  if (!login.ok()) throw Error("Log in with the seeded QA account");
  if (record) {
    const { patients } = await (await p.request.get("/api/patients")).json();
    const selected =
      patients.find((v) => v.name.includes("Demo Visit")) ||
      patients.find((v) => v.visitCount);
    if (!selected)
      throw Error("Seed QA database with a sample patient and visit first");
    fixture.id = selected.id;
  }
  await goto("/");
  await p.locator(".metric").first().waitFor();
  await snap("dashboard");
  await dialog(
    "notifications",
    p.getByRole("button", { name: /^Notifications/ }),
  );
  await button("30 days").click();
  await p.locator(".metric").first().waitFor();
  await snap("monthly");
  await button("Custom date").click();
  await p.locator(".metric").first().waitFor();
  await snap("custom");
  await button("Collapse sidebar").click();
  await snap("collapsed");
  await button("Expand sidebar").click();
  await goto("/patients");
  await snap("patients");
  await goto("/patients/new");
  await snap("registration");
  const patient = "/patients/" + fixture.id;
  await goto(patient + "/edit");
  await snap("patient-edit");
  await goto(patient);
  await snap("patient");
  await dialog("visit", button("Record visit"));
  await dialog("consent", button("Manage consent"));
  await dialog("patient-reminder", button("Schedule reminder"));
  await goto("/appointments");
  await snap("appointments");
  await dialog("hours", button("Availability"));
  await dialog("walk-in", button("Walk-in"));
  await dialog("patient-picker", button("Book appointment"));
  await button("Month").click();
  await p.locator(".apt-month").waitFor();
  await snap("calendar-month");
  await button("Week").click();
  await p.locator(".apt-week").waitFor();
  await snap("calendar-week");
  await goto("/appointments?patient=" + fixture.id);
  await p.getByLabel("Appointment date", { exact: true }).waitFor();
  await snap("booking");
  await goto("/follow-ups");
  await snap("follow-ups");
  await dialog("schedule", button("Schedule reminder"));
  await goto("/profile");
  await snap("profile");
  if (failures.length) throw Error(failures.join("\n"));
  if (record) await writeFile(file, JSON.stringify(fixture));
  console.log(
    shots.length +
      " desktop screenshots " +
      (record ? "recorded" : "identical") +
      " (" +
      shots.join(", ") +
      ")",
  );
} finally {
  await browser.close();
}
