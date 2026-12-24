import test from "node:test";
import assert from "node:assert/strict";
import { TestD1, TEST_TOKEN_A, TEST_TOKEN_B, TEST_TOKEN_C } from "./helpers.js";
import {
  deleteToken,
  listTokens,
  normalizeHouseholdId,
  normalizeToken,
  upsertToken,
} from "../src/tokens.js";

test("normalizeToken accepts even-length hex tokens of 64 to 512 characters", () => {
  assert.equal(normalizeToken(TEST_TOKEN_A.toUpperCase()), TEST_TOKEN_A);
  assert.equal(normalizeToken(`  ${TEST_TOKEN_B}  `), TEST_TOKEN_B);
  assert.equal(normalizeToken("a".repeat(512)), "a".repeat(512));
});

test("normalizeToken rejects invalid values", () => {
  assert.equal(normalizeToken("a".repeat(62)), null);
  assert.equal(normalizeToken("a".repeat(514)), null);
  assert.equal(normalizeToken("a".repeat(65)), null);
  assert.equal(normalizeToken(`${`a`.repeat(63)}g`), null);
  assert.equal(normalizeToken(`${`a`.repeat(64)} `), TEST_TOKEN_A);
  assert.equal(normalizeToken(""), null);
  assert.equal(normalizeToken(null), null);
  assert.equal(normalizeToken(undefined), null);
  assert.equal(normalizeToken(12345), null);
  assert.equal(normalizeToken(["a".repeat(64)]), null);
});

test("normalizeHouseholdId trims valid IDs and rejects bad values", () => {
  assert.equal(normalizeHouseholdId("  house-1  "), "house-1");
  assert.equal(normalizeHouseholdId("x".repeat(128)), "x".repeat(128));
  assert.equal(normalizeHouseholdId(""), null);
  assert.equal(normalizeHouseholdId("   "), null);
  assert.equal(normalizeHouseholdId("x".repeat(129)), null);
  assert.equal(normalizeHouseholdId("house\n1"), null);
  assert.equal(normalizeHouseholdId(null), null);
});

test("upsertToken stores tokens and listTokens filters by household and type", async (t) => {
  const db = new TestD1();
  t.after(() => db.close());
  const now = "2026-12-24T12:00:00.000Z";

  await upsertToken(db, { token: TEST_TOKEN_A, type: "activity", householdId: "house-1", nowIso: now });
  await upsertToken(db, { token: TEST_TOKEN_B, type: "push_to_start", householdId: "house-1", nowIso: now });
  await upsertToken(db, { token: TEST_TOKEN_C, type: "activity", householdId: "house-2", nowIso: now });

  assert.deepEqual(await listTokens(db, { householdId: "house-1", type: "activity" }), [TEST_TOKEN_A]);
  assert.deepEqual(await listTokens(db, { householdId: "house-1", type: "push_to_start" }), [TEST_TOKEN_B]);
  assert.deepEqual(await listTokens(db, { householdId: "house-2", type: "activity" }), [TEST_TOKEN_C]);
  assert.deepEqual(await listTokens(db, { householdId: "house-3", type: "activity" }), []);
});

test("upsertToken updates an existing token and keeps created_at", async (t) => {
  const db = new TestD1();
  t.after(() => db.close());
  const firstTime = "2026-12-24T12:00:00.000Z";
  const secondTime = "2026-12-24T12:05:00.000Z";

  await upsertToken(db, { token: TEST_TOKEN_A, type: "activity", householdId: "house-1", nowIso: firstTime });
  await upsertToken(db, { token: TEST_TOKEN_A, type: "push_to_start", householdId: "house-2", nowIso: secondTime });

  const row = await db.prepare("SELECT * FROM live_activity_tokens WHERE token = ?").bind(TEST_TOKEN_A).first();
  assert.equal(row.token_type, "push_to_start");
  assert.equal(row.household_id, "house-2");
  assert.equal(row.created_at, firstTime);
  assert.equal(row.updated_at, secondTime);

  const count = await db.prepare("SELECT COUNT(*) AS count FROM live_activity_tokens").first();
  assert.equal(count.count, 1);
});

test("the schema rejects unknown token types", async (t) => {
  const db = new TestD1();
  t.after(() => db.close());
  await assert.rejects(
    db
      .prepare("INSERT INTO live_activity_tokens (token, token_type, household_id, created_at, updated_at) VALUES (?, ?, ?, ?, ?)")
      .bind(TEST_TOKEN_A, "bogus", "house-1", "2026-12-24T12:00:00.000Z", "2026-12-24T12:00:00.000Z")
      .run(),
  );
});

test("deleteToken removes a token once and reports the result", async (t) => {
  const db = new TestD1();
  t.after(() => db.close());
  await upsertToken(db, {
    token: TEST_TOKEN_A,
    type: "activity",
    householdId: "house-1",
    nowIso: "2026-12-24T12:00:00.000Z",
  });

  assert.equal(await deleteToken(db, TEST_TOKEN_A), true);
  assert.equal(await deleteToken(db, TEST_TOKEN_A), false);
  assert.deepEqual(await listTokens(db, { householdId: "house-1", type: "activity" }), []);
});
