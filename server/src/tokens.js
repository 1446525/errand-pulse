export const TOKEN_TYPES = Object.freeze(["activity", "push_to_start"]);
export const MAX_HOUSEHOLD_ID_LENGTH = 128;

// ActivityKit push tokens are hex strings. Accept 32 to 256 bytes (64 to 512 hex characters).
const TOKEN_PATTERN = /^(?:[0-9a-f]{2}){32,256}$/;
const CONTROL_CHARACTER_PATTERN = /[\u0000-\u001f\u007f]/;

export function normalizeToken(value) {
  if (typeof value !== "string") return null;
  const normalized = value.trim().toLowerCase();
  return TOKEN_PATTERN.test(normalized) ? normalized : null;
}

export function normalizeHouseholdId(value) {
  if (typeof value !== "string") return null;
  const normalized = value.trim();
  if (normalized.length === 0 || normalized.length > MAX_HOUSEHOLD_ID_LENGTH) return null;
  if (CONTROL_CHARACTER_PATTERN.test(normalized)) return null;
  return normalized;
}

export async function upsertToken(db, { token, type, householdId, nowIso }) {
  await db
    .prepare(
      `INSERT INTO live_activity_tokens (token, token_type, household_id, created_at, updated_at)
       VALUES (?, ?, ?, ?, ?)
       ON CONFLICT(token) DO UPDATE SET
         token_type = excluded.token_type,
         household_id = excluded.household_id,
         updated_at = excluded.updated_at`,
    )
    .bind(token, type, householdId, nowIso, nowIso)
    .run();
}

export async function listTokens(db, { householdId, type }) {
  const { results } = await db
    .prepare(
      `SELECT token FROM live_activity_tokens
       WHERE household_id = ? AND token_type = ?
       ORDER BY created_at ASC, token ASC`,
    )
    .bind(householdId, type)
    .all();
  return (results ?? []).map((row) => row.token);
}

export async function deleteToken(db, token) {
  const result = await db.prepare("DELETE FROM live_activity_tokens WHERE token = ?").bind(token).run();
  return (result?.meta?.changes ?? 0) > 0;
}
