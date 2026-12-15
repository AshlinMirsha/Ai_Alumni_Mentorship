import test from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const { chromium } = require(process.env.PLAYWRIGHT_MODULE || "playwright");
const origin = process.env.TEST_APP_ORIGIN || "http://127.0.0.1:3000";

test("Explore Alumni Directory sends signed-out visitors to sign-in with their destination", async () => {
  const browser = await chromium.launch();
  try {
    const page = await browser.newPage();
    const errors = [];
    page.on("pageerror", (error) => errors.push(error.message));
    await page.goto(origin);
    await page.getByRole("link", { name: "Explore Alumni Directory" }).click();
    await page.waitForURL((url) => url.pathname === "/login" && url.searchParams.get("next") === "/alumni");
    assert.equal(new URL(page.url()).origin, new URL(origin).origin);
    assert.equal(await page.getByRole("heading", { name: "Welcome back" }).count(), 1);
    assert.equal(await page.getByText("Demo Credentials").count(), 0);
    assert.deepEqual(errors, []);
  } finally {
    await browser.close();
  }
});

test("same-origin login and both registration forms reach input validation", async () => {
  const browser = await chromium.launch();
  try {
    const page = await browser.newPage();
    await page.goto(origin + "/login");
    for (const endpoint of ["login", "register-student", "register-alumni"]) {
      const response = await page.evaluate(async (route) => {
        const res = await fetch("/api/auth/" + route, {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: "{}",
        });
        return { status: res.status, body: await res.json() };
      }, endpoint);
      assert.equal(response.status, 400, JSON.stringify(response));
    }
  } finally {
    await browser.close();
  }
});

test("protected pages ignore browser demo flags and direct signed-out URLs", async () => {
  const browser = await chromium.launch();
  try {
    const page = await browser.newPage();
    await page.addInitScript(() => {
      localStorage.setItem("alumnipath_demo_auth_session_v1", JSON.stringify({ role: "student", isAuthenticated: true }));
    });
    for (const pathname of ["/dashboard", "/alumni", "/alumni/test", "/mentorship", "/messages",
      "/career-assistant", "/career-roadmap", "/resume-review", "/settings", "/alumni-dashboard"]) {
      await page.goto(origin + pathname);
      const url = new URL(page.url());
      assert.equal(url.pathname, "/login", pathname);
      assert.equal(url.searchParams.get("next"), pathname);
    }
  } finally {
    await browser.close();
  }
});

test("a landing topic preserves the directory search through login and registration", async () => {
  const browser = await chromium.launch();
  try {
    const page = await browser.newPage();
    await page.goto(origin);
    await page.getByRole("link", { name: /Cloud & Infrastructure/ }).click();
    const destination = "/alumni?q=Infrastructure";
    await page.waitForURL((url) => url.pathname === "/login" && url.searchParams.get("next") === destination);
    const signupHref = "/signup?" + new URLSearchParams({ next: destination });
    const signup = page.getByRole("link", { name: /apply to join cohort/i })
      .and(page.locator(`a[href="${signupHref}"]`));
    await signup.click();
    await page.waitForURL((url) => url.pathname === "/signup" && url.searchParams.get("next") === destination);
  } finally {
    await browser.close();
  }
});

const stagingEmail = process.env.TEST_STUDENT_EMAIL;
const stagingPassword = process.env.TEST_STUDENT_PASSWORD;
const alumniEmail = process.env.TEST_ALUMNI_EMAIL;
const alumniPassword = process.env.TEST_ALUMNI_PASSWORD;

test("a staged alumni mentor can sign in, reload the alumni dashboard, and sign out", {
  timeout: 40000,
  skip: !alumniEmail || !alumniPassword ? "A dedicated staging alumni account is required" : false,
}, async () => {
  const browser = await chromium.launch();
  try {
    const page = await browser.newPage();
    await page.goto(origin + "/login");
    await page.locator("#login-email").fill(alumniEmail);
    await page.locator("#login-password").fill(alumniPassword);
    await page.getByRole("button", { name: /sign in/i }).click();
    const dashboard = (url) => url.pathname === "/alumni-dashboard";
    await page.waitForURL(dashboard);
    await page.reload();
    assert.equal(dashboard(new URL(page.url())), true);
    await page.goto(origin + "/settings");
    await page.getByRole("button", { name: "Log Out of Account" }).click();
    await page.getByRole("dialog").getByRole("button", { name: /sign out/i }).click();
    await page.waitForURL("**/login");
    await page.goto(origin + "/alumni-dashboard");
    assert.equal(new URL(page.url()).pathname, "/login");
  } finally {
    await browser.close();
  }
});

test("a staged student can sign in, refresh an empty workspace, and sign out", {
  timeout: 40000,
  skip: !stagingEmail || !stagingPassword ? "A dedicated staging student account is required" : false,
}, async () => {
  const browser = await chromium.launch();
  try {
    const page = await browser.newPage();
    const errors = [];
    page.on("pageerror", (error) => errors.push(error.message));
    page.on("console", (message) => {
      if (/getServerSnapshot should be cached|Maximum update depth exceeded|hydration failed/i.test(message.text())) {
        errors.push(message.text());
      }
    });
    await page.goto(origin + "/dashboard");
    await page.locator("#login-email").fill(stagingEmail);
    await page.locator("#login-password").fill("AlumniPathWrongPassword!");
    await page.getByRole("button", { name: /sign in/i }).click();
    await page.getByText(/invalid email or password/i).waitFor();
    await page.locator("#login-password").fill(stagingPassword);
    await page.getByRole("button", { name: /sign in/i }).click();
    await page.waitForURL("**/dashboard");
    await page.getByText(/Recommended Alumni for You/).waitFor();
    await page.reload();
    await page.getByText(/Recommended Alumni for You/).waitFor();
    await page.route("**/api/workspace", (route) => route.fulfill({
      status: 503,
      json: { error: "Workspace database is temporarily unavailable." },
    }));
    await page.reload();
    await page.getByRole("alert").filter({ hasText: "Workspace database is temporarily unavailable." }).waitFor();
    await page.unroute("**/api/workspace");
    await page.getByRole("button", { name: "Retry" }).click();
    await page.getByText(/Recommended Alumni for You/).waitFor();
    assert.deepEqual(errors, []);
    await page.goto(origin + "/settings");
    await page.getByRole("button", { name: "Log Out of Account" }).click();
    await page.getByRole("dialog").getByRole("button", { name: /sign out/i }).click();
    await page.waitForURL("**/login");
    await page.goto(origin + "/dashboard");
    assert.equal(new URL(page.url()).pathname, "/login");
  } finally {
    await browser.close();
  }
});
