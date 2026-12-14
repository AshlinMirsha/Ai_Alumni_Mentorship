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
