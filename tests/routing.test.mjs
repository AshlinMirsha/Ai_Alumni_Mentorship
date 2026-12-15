import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import ts from "typescript";

const input = readFileSync(new URL("../src/lib/auth/destination.ts", import.meta.url), "utf8");
const source = ts.transpile(input, { module: ts.ModuleKind.CommonJS });
const exports = {};
new Function("exports", source)(exports);
const { safeDestination, loginDestination } = exports;

test("protected internal destinations survive sign-in, including search parameters", () => {
  assert.equal(safeDestination("/alumni"), "/alumni");
  assert.equal(safeDestination("/alumni/550e8400-e29b-41d4-a716-446655440000"), "/alumni/550e8400-e29b-41d4-a716-446655440000");
  assert.equal(safeDestination("/messages?conversationId=test"), "/messages?conversationId=test");
  assert.equal(loginDestination("/alumni"), "/login?next=%2Falumni");
});

test("redirect validation rejects external, malformed, and recursive destinations", () => {
  for (const candidate of [
    null, "/login", "/signup?next=/alumni", "https://example.com/alumni", "//example.com/alumni",
    "/\\example.com/alumni", "/%2f%2fexample.com", "/alumni/../login", "/alumni\n", "/api/auth/callback",
  ]) {
    assert.equal(safeDestination(candidate), null, String(candidate));
  }
});

test("auth preserves the browser's loopback origin in development", () => {
  const input = readFileSync(new URL("../src/lib/auth/origin.ts", import.meta.url), "utf8");
  const source = ts.transpile(input, { module: ts.ModuleKind.CommonJS });
  const auth = {};
  const env = { NODE_ENV: "development", APP_BASE_URL: "http://localhost:3000" };
  new Function("exports", "process", source)(auth, { env });

  const request = (origin, host = "127.0.0.1:3000") => new Request(
    "http://localhost:3000/api/auth/register-student",
    { headers: { origin, host } },
  );

  for (const baseUrl of [undefined, "http://localhost:3000"]) {
    env.APP_BASE_URL = baseUrl;
    const signup = request("http://127.0.0.1:3000");
    assert.equal(auth.appOrigin(signup), "http://127.0.0.1:3000");
    assert.equal(auth.sameOrigin(signup), true);
    assert.equal(auth.sameOrigin(request("http://localhost:3000")), false);
    assert.equal(auth.sameOrigin(request("https://example.com")), false);
    assert.equal(auth.sameOrigin(request("http://127.0.0.1:4000", "127.0.0.1:4000")), false);
    assert.equal(auth.sameOrigin(request("http://localhost:3000", "localhost:3000")), true);
  }

  env.NODE_ENV = "production";
  env.APP_BASE_URL = "https://app.example.com";
  assert.equal(auth.sameOrigin(request("http://127.0.0.1:3000")), false);
  assert.equal(auth.sameOrigin(request("https://app.example.com")), true);
});

test("auth mutations require an exact configured origin and reject cross-origin browser metadata", () => {
  const input = readFileSync(new URL("../src/lib/auth/origin.ts", import.meta.url), "utf8");
  const source = ts.transpile(input, { module: ts.ModuleKind.CommonJS });
  const auth = {};
  const trusted = "https://app.example.com";
  const env = { NODE_ENV: "production", APP_BASE_URL: trusted + "/" };
  new Function("exports", "process", source)(auth, { env });

  const mutation = (headers) => new Request("https://untrusted.example/api/auth/login", {
    method: "POST",
    headers: { host: "untrusted.example", "x-forwarded-host": "untrusted.example", ...headers },
  });

  assert.equal(auth.mutationOrigin(mutation({ origin: trusted })), trusted);
  assert.equal(auth.mutationOrigin(mutation({ origin: trusted, "sec-fetch-site": "same-origin" })), trusted);
  for (const headers of [
    {}, { "sec-fetch-site": "same-origin" }, { origin: "null" },
    { origin: "http://app.example.com" }, { origin: "https://app.example.com:8443" },
    { origin: "https://other.example.com" }, { origin: "https://untrusted.example" },
    { origin: trusted, "sec-fetch-site": "same-site" },
    { origin: trusted, "sec-fetch-site": "cross-site" },
  ]) {
    assert.equal(auth.sameOrigin(mutation(headers)), false, JSON.stringify(headers));
  }

  for (const invalid of [undefined, "not a URL", "https://*.example.com", trusted + "/login"]) {
    env.APP_BASE_URL = invalid;
    assert.equal(auth.appOrigin(mutation({ origin: trusted })), null);
    assert.equal(auth.sameOrigin(mutation({ origin: trusted })), false);
  }
});

test("the roadmap store returns one snapshot for an empty or unreadable roadmap", () => {
  const compile = (file) => ts.transpile(readFileSync(new URL(file, import.meta.url), "utf8"), { module: ts.ModuleKind.CommonJS });
  const defaults = {};
  new Function("exports", compile("../src/lib/workspace-defaults.ts"))(defaults);
  const storage = {};
  const window = {};
  new Function("exports", "require", "window", compile("../src/lib/dashboard-storage.ts"))(
    storage,
    (specifier) => {
      assert.equal(specifier, "@/lib/workspace-defaults");
      return defaults;
    },
    window,
  );
  const original = storage.loadRoadmapStages();
  assert.strictEqual(original, storage.loadRoadmapStages());
  assert.deepEqual(original, []);
});
