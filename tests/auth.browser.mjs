import test from "node:test";
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { chromium } from "playwright";

const origin = process.env.TEST_APP_ORIGIN;
const mailbox = process.env.AUTH_TEST_MAILPIT_URL;
const sessionCookie = /^sb-.+-auth-token(?:\.\d+)?$/;

async function openAuthEmail(page, email, ignoreIds = new Set()) {
  for (let attempt = 0; attempt < 30; attempt++) {
    const list = await fetch(new URL("/api/v1/messages", mailbox));
    assert.equal(list.ok, true, "Mailpit should be available");
    const { messages } = await list.json();
    const message = messages?.find(({ ID, To }) => !ignoreIds.has(ID) && To.some(({ Address }) => Address === email));
    if (message) {
      const response = await fetch(new URL("/api/v1/message/" + message.ID, mailbox));
      assert.equal(response.ok, true);
      const { Text } = await response.json();
      const link = Text.match(/https?:\/\/[^\s<>]+\/(?:auth\/v1\/)?verify\?[^\s<>]+/)?.[0];
      assert.ok(link, "The confirmation email should contain a Supabase verification URL");
      await page.goto(link);
      return;
    }
    await new Promise((resolve) => setTimeout(resolve, 500));
  }
  assert.fail("The confirmation email did not arrive in Mailpit");
}

for (const role of ["student", "alumni"]) {
  test(`real ${role} registration, login, protected dashboard, refresh, and logout`, {
    skip: !origin || !mailbox ? "A disposable Supabase stack and its Mailpit URL are required" : false,
    timeout: 90000,
  }, async () => {
    const browser = await chromium.launch();
    try {
      const context = await browser.newContext();
      const page = await context.newPage();
      const email = `alumnipath-e2e-${role}-${randomUUID()}@example.com`;
      const password = `AlumniPath-${randomUUID()}!`;
      const dashboard = role === "student" ? "/dashboard" : "/alumni-dashboard";
      const isDashboard = (url) => url.origin === new URL(origin).origin && url.pathname === dashboard;
      await page.goto(origin + dashboard);
      assert.equal(new URL(page.url()).pathname, "/login");

      await page.goto(origin + "/signup");
      await page.getByRole("tab", { name: role === "student" ? "Student Mentee" : "Alumni Mentor" }).click();
      await page.locator("#signup-name").fill("AlumniPath Browser Test");
      await page.locator("#signup-email").fill(email);
      await page.locator("#signup-password").fill(password);
      await page.locator("#signup-confirm-password").fill(password);
      await page.locator("#signup-institution").fill("AlumniPath Test College");
      if (role === "student") {
        await page.locator("#signup-dept").fill("Engineering");
        await page.locator("#signup-academic-year").selectOption("Senior (4th Year)");
      } else {
        await page.locator("#signup-role").fill("Engineering Mentor");
        await page.locator("#signup-company").fill("AlumniPath Test Company");
        await page.locator("#signup-grad-year").selectOption("2020");
      }
      await page.locator("#signup-terms").check();
      const registration = page.waitForResponse((res) => res.url().endsWith("/api/auth/register-" + role));
      await page.getByRole("button", { name: "Submit Cohort Application" }).click();
      const signup = await registration;
      assert.equal(signup.status(), 201);
      assert.deepEqual(await signup.json(), { success: true, requiresEmailConfirmation: true, redirectUrl: dashboard });
      await openAuthEmail(page, email);
      await page.waitForURL(isDashboard);

      const workspace = async () => {
        const response = await page.request.get(origin + "/api/workspace");
        assert.equal(response.status(), 200);
        const { profile } = await response.json();
        assert.equal(profile.role, role);
        assert.equal(profile.email, email);
        return profile.id;
      };
      const userId = await workspace();

      const logout = async () => {
        await page.goto(origin + "/settings");
        await page.getByRole("button", { name: "Log Out of Account" }).click();
        const signingOut = page.waitForResponse((res) => res.url().endsWith("/api/auth/logout"));
        await page.getByRole("dialog").getByRole("button", { name: "Sign Out" }).click();
        assert.equal((await signingOut).status(), 200);
        await page.waitForURL((url) => url.pathname === "/login");
        assert.equal((await context.cookies()).some(({ name }) => sessionCookie.test(name)), false);
        const response = await page.request.get(origin + dashboard, { maxRedirects: 0 });
        assert.equal(response.status(), 307);
        assert.equal(new URL(response.headers().location, origin).pathname, "/login");
        assert.equal((await page.request.get(origin + "/api/workspace")).status(), 401);
      };
      await logout();

      await page.goto(origin + "/login");
      await page.getByRole("tab", { name: role === "student" ? "Student Portal" : "Alumni Mentor" }).click();
      await page.locator("#login-email").fill(email);
      await page.locator("#login-password").fill("This is the wrong password!");
      const invalidLogin = page.waitForResponse((res) => res.url().endsWith("/api/auth/login"));
      await page.getByRole("button", { name: "Sign in to Platform" }).click();
      assert.equal((await invalidLogin).status(), 401);
      await page.getByRole("alert").getByText("Invalid email or password.").waitFor();

      await page.locator("#login-password").fill(password);
      const validLogin = page.waitForResponse((res) => res.url().endsWith("/api/auth/login"));
      await page.getByRole("button", { name: "Sign in to Platform" }).click();
      const login = await validLogin;
      assert.equal(login.status(), 200);
      assert.deepEqual(await login.json(), { success: true, user: { role }, redirectUrl: dashboard });
      const headers = (await login.headerValues("set-cookie")).filter((value) => sessionCookie.test(value.split("=")[0]));
      assert.ok(headers.length, "Login must emit at least one Supabase session cookie");
      for (const value of headers) {
        assert.match(value, /; Path=\/;/i);
        assert.match(value, /; SameSite=lax/i);
        assert.doesNotMatch(value, /; Domain=/i);
        assert.equal(/; Secure(?:;|$)/i.test(value), origin.startsWith("https:"));
      }
      await page.getByRole("link", { name: "Continue to Workspace" }).click();
      await page.waitForURL(isDashboard);
      assert.equal(await workspace(), userId);
      await page.reload();
      await page.waitForURL(isDashboard);
      assert.equal(await workspace(), userId);
      await page.goto(origin + dashboard);
      assert.equal(isDashboard(new URL(page.url())), true);
      if (role === "student") {
        await page.goto(origin + "/alumni-dashboard");
        await page.waitForURL(isDashboard);
      }
      await logout();

      const messagesBeforeRecovery = await fetch(new URL("/api/v1/messages", mailbox));
      assert.equal(messagesBeforeRecovery.ok, true, "Mailpit should be available");
      const { messages: priorMessages } = await messagesBeforeRecovery.json();
      const priorIds = new Set(priorMessages?.filter(({ To }) => To.some(({ Address }) => Address === email)).map(({ ID }) => ID));
      await page.goto(origin + "/forgot-password");
      await page.getByLabel("Email address").fill(email);
      const recoveryRequest = page.waitForResponse((res) => res.url().endsWith("/api/auth/password"));
      await page.getByRole("button", { name: "Send recovery email" }).click();
      assert.equal((await recoveryRequest).status(), 200);
      await page.getByRole("status").waitFor();
      await openAuthEmail(page, email, priorIds);
      await page.waitForURL((url) => url.origin === new URL(origin).origin && url.pathname === "/reset-password");
      const newPassword = `AlumniPath-Reset-${randomUUID()}!`;
      await page.getByLabel("New password").fill(newPassword);
      await page.getByLabel("Confirm password").fill(newPassword);
      const passwordUpdate = page.waitForResponse((res) => res.url().endsWith("/api/auth/password"));
      await page.getByRole("button", { name: "Update password" }).click();
      assert.equal((await passwordUpdate).status(), 200);
      await page.getByRole("status").waitFor();

      await page.goto(origin + "/login");
      await page.getByRole("tab", { name: role === "student" ? "Student Portal" : "Alumni Mentor" }).click();
      await page.locator("#login-email").fill(email);
      await page.locator("#login-password").fill(newPassword);
      const relogin = page.waitForResponse((res) => res.url().endsWith("/api/auth/login"));
      await page.getByRole("button", { name: "Sign in to Platform" }).click();
      assert.equal((await relogin).status(), 200);
      await page.getByRole("link", { name: "Continue to Workspace" }).click();
      await page.waitForURL(isDashboard);
      await logout();
    } finally {
      await browser.close();
    }
  });
}
