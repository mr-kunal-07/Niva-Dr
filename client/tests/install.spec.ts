import { expect, test, type Page } from "@playwright/test";
import { existsSync } from "node:fs";
import { readFile, stat } from "node:fs/promises";

const apkUrl = "/api/android/Niva-Clinic.apk";
const localApk = "../mobile apk/Niva-Clinic.apk";

async function apkLink(page: Page) {
  const link = page.getByRole("link", { name: "Install APK", exact: true });
  await expect(link).toBeVisible();
  await expect(link).toHaveAttribute("href", apkUrl);
  await expect(link).toHaveAttribute("download", /^(?:Niva-Clinic\.apk)?$/);
  return link;
}

async function checkAndroidDownload(page: Page) {
  await page.setViewportSize({ width: 360, height: 740 });
  await page.addInitScript(() => {
    Object.defineProperty(navigator, "userAgent", {
      value:
        "Mozilla/5.0 (Linux; Android 14) Chrome/130.0 Mobile Safari/537.36",
    });
  });
  await page.goto("/profile");
  if (!existsSync(localApk)) {
    await expect(page.getByRole("button", { name: "Retry APK" })).toBeVisible();
    return;
  }
  const link = await apkLink(page);
  await page.setViewportSize({ width: 320, height: 640 });
  await expect(link).toBeInViewport();
  await expect(page.getByRole("button", { name: "Logout" })).toBeInViewport();
  expect(
    await page.evaluate(() => document.documentElement.scrollWidth),
  ).toBeLessThanOrEqual(320);
  await page.screenshot({ path: "test-results/apk-320.png" });
  const { size } = await stat(localApk);
  const head = await page.request.head(apkUrl);
  expect(head.status()).toBe(200);
  expect(head.headers()["content-length"]).toBe(String(size));
  expect(head.headers()["content-type"]).toBe(
    "application/vnd.android.package-archive",
  );
  expect(head.headers()["content-disposition"]).toMatch(
    /^attachment;\s*filename="?Niva-Clinic\.apk"?$/i,
  );
  const range = await page.request.get(apkUrl, {
    headers: { Range: "bytes=0-3" },
  });
  expect(range.status()).toBe(206);
  expect(range.headers()["content-range"]).toBe("bytes 0-3/" + size);
  expect((await range.body()).toString("hex")).toBe("504b0304");

  const pending = page.waitForEvent("download");
  await link.click();
  const download = await pending;
  expect(download.suggestedFilename()).toBe("Niva-Clinic.apk");
  const actual = await readFile(await download.path());
  expect(actual.length).toBe(size);
  expect(actual.equals(await readFile(localApk))).toBe(true);
}

test.use({
  baseURL: "http://127.0.0.1:18787",
  viewport: { width: 1360, height: 880 },
  serviceWorkers: "allow",
  launchOptions: {
    executablePath: process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH,
  },
});
test("Profile APK download, mobile install prompt, offline boundary and desktop isolation", async ({
  page,
  context,
}) => {
  if (!process.env.DATABASE_URL?.includes("@127.0.0.1:55439/"))
    throw Error("Use test-db.ps1 env first");
  test.setTimeout(60000);
  expect((await page.request.get(apkUrl)).status()).toBe(401);
  const setup = (await (await page.request.get("/api/session")).json()).setup;
  const login = await page.request.post("/api/" + (setup ? "setup" : "login"), {
    headers: { "X-Niva": "1" },
    data: { email: "doctor@example.test", password: "QA-only! Test 50201" },
  });
  expect(login.ok()).toBeTruthy();
  const manifest = page.locator('link[rel="manifest"]');
  const install = page.getByRole("button", { name: "Install", exact: true });
  await page.goto("/profile");
  await expect(
    page.getByRole("heading", { name: "Profile", exact: true }),
  ).toBeVisible();
  if (existsSync(localApk)) {
    await apkLink(page);
    await page.screenshot({ path: "test-results/apk-desktop.png" });
  }
  await expect(manifest).toHaveCount(0);
  await expect(install).toHaveCount(0);
  expect(
    await page.evaluate(
      async () => (await navigator.serviceWorker.getRegistrations()).length,
    ),
  ).toBe(0);
  await page.setViewportSize({ width: 360, height: 740 });
  await expect(manifest).toHaveAttribute("href", "/niva-manifest.json");
  await expect(page.locator('link[rel="apple-touch-icon"]')).toHaveAttribute(
    "href",
    "/niva-apple.png",
  );
  await expect(install).toBeVisible();
  const descriptor = await (
    await page.request.get("/niva-manifest.json")
  ).json();
  expect(descriptor).toMatchObject({
    id: "/",
    scope: "/",
    start_url: "/",
    display: "standalone",
  });
  expect(descriptor.icons.map((icon: { sizes: string }) => icon.sizes)).toEqual(
    ["192x192", "512x512", "512x512"],
  );
  for (const icon of descriptor.icons) {
    const png = await (await page.request.get(icon.src)).body();
    expect(png.toString("ascii", 1, 4)).toBe("PNG");
    expect(png.readUInt32BE(16) + "x" + png.readUInt32BE(20)).toBe(icon.sizes);
  }
  await expect
    .poll(() =>
      page.evaluate(
        async () =>
          !!(await navigator.serviceWorker.getRegistration("/"))?.active,
      ),
    )
    .toBe(true);
  await page.evaluate(() => {
    const event = Object.assign(
      new Event("beforeinstallprompt", { cancelable: true }),
      {
        prompt: async () => {
          document.body.dataset.install = "called";
          return { outcome: "dismissed" };
        },
      },
    );
    window.dispatchEvent(event);
  });
  await install.click();
  await expect(page.locator("body")).toHaveAttribute("data-install", "called");
  await expect(
    page.getByRole("status").filter({ hasText: "Add to Home" }),
  ).toBeVisible();
  await page.evaluate(() => window.dispatchEvent(new Event("appinstalled")));
  await expect(install).toHaveCount(0);
  // Reuse the authenticated browser context without changing the later iOS UA.
  const android = await context.newPage();
  try {
    await checkAndroidDownload(android);
  } finally {
    await android.close();
  }
  await page.setViewportSize({ width: 1360, height: 880 });
  await expect(manifest).toHaveCount(0);
  await expect(install).toHaveCount(0);
  await page.setViewportSize({ width: 390, height: 844 });
  await page.goto("/");
  await expect(
    page.getByRole("heading", { name: "Dashboard", exact: true }),
  ).toBeVisible();
  await expect
    .poll(() =>
      page.evaluate(() => Boolean(navigator.serviceWorker.controller)),
    )
    .toBe(true);
  expect(await page.evaluate(() => caches.keys())).toEqual([]);
  try {
    await context.setOffline(true);
    const offline = await page.goto("/");
    expect(offline?.status()).toBe(503);
    await expect(
      page.getByRole("heading", { name: "Connection needed" }),
    ).toBeVisible();
    expect(
      await page.evaluate(() =>
        fetch("/api/patients").then(
          () => true,
          () => false,
        ),
      ),
    ).toBe(false);
    expect(await page.evaluate(() => caches.keys())).toEqual([]);
  } finally {
    await context.setOffline(false);
  }
  await page.getByRole("link", { name: "Try again" }).click();
  await expect(
    page.getByRole("heading", { name: "Dashboard", exact: true }),
  ).toBeVisible();
  await page.addInitScript(() => {
    Object.defineProperty(navigator, "userAgent", { value: "iPhone Safari" });
    window.addEventListener("beforeinstallprompt", (event) => {
      event.preventDefault();
      event.stopImmediatePropagation();
    });
  });
  await page.goto("/profile");
  await install.click();
  const guidance = page
    .getByRole("status")
    .filter({ hasText: "Safari, tap Share" });
  await expect(guidance).toBeVisible();
  await install.click();
  await expect(guidance).toHaveCount(0);
  await page.addInitScript(() => {
    Object.defineProperty(navigator, "standalone", { value: true });
  });
  await page.reload();
  await expect(
    page.getByRole("heading", { name: "Profile", exact: true }),
  ).toBeVisible();
  await expect(install).toHaveCount(0);
  await page.goto("/book/" + "a".repeat(43));
  await expect(
    page.getByRole("heading", { name: "Book an appointment", exact: true }),
  ).toBeVisible();
  await expect(manifest).toHaveCount(0);
});
