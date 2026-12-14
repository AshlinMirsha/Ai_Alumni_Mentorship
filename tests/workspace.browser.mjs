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
    assert.equal(await page.getByRole("heading", { name: "Welcome back" }).count(), 1);
    assert.equal(await page.getByText("Demo Credentials").count(), 0);
    assert.deepEqual(errors, []);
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
      "/career-assistant", "/career-roadmap", "/resume-review", "/settings"]) {
      await page.goto(origin + pathname);
      const url = new URL(page.url());
      assert.equal(url.pathname, "/login", pathname);
      assert.equal(url.searchParams.get("next"), pathname);
    }
  } finally {
    await browser.close();
  }
});

const stagingEmail = process.env.TEST_STUDENT_EMAIL;
const stagingPassword = process.env.TEST_STUDENT_PASSWORD;

test("a staged student can sign in, refresh an empty workspace, and sign out", {
  timeout: 25000,
  skip: !stagingEmail || !stagingPassword ? "A dedicated staging student account is required" : false,
}, async () => {
  const browser = await chromium.launch();
  try {
    const page = await browser.newPage();
    const errors = [];
    page.on("pageerror", (error) => errors.push(error.message));
    await page.goto(origin + "/dashboard");
    await page.locator("#login-email").fill(stagingEmail);
    await page.locator("#login-password").fill(stagingPassword);
    await page.getByRole("button", { name: /sign in/i }).click();
    await page.waitForURL("**/dashboard");
    await page.getByText(/Recommended Alumni for You/).waitFor();
    await page.reload();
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
