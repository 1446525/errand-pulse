import { readdirSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { DatabaseSync } from "node:sqlite";
import { generateKeyPairSync } from "node:crypto";

const migrationsDirectory = join(dirname(fileURLToPath(import.meta.url)), "..", "migrations");

function loadMigrations() {
  return readdirSync(migrationsDirectory)
    .filter((name) => name.endsWith(".sql"))
    .sort()
    .map((name) => readFileSync(join(migrationsDirectory, name), "utf8"));
}

class TestStatement {
  #database;
  #sql;
  #parameters = [];

  constructor(database, sql) {
    this.#database = database;
    this.#sql = sql;
  }

  bind(...parameters) {
    this.#parameters = parameters;
    return this;
  }

  async first(columnName) {
    const row = this.#database.prepare(this.#sql).get(...this.#parameters);
    if (row === undefined) return null;
    if (columnName !== undefined) return row[columnName] ?? null;
    return { ...row };
  }

  async all() {
    const rows = this.#database.prepare(this.#sql).all(...this.#parameters);
    return { results: rows.map((row) => ({ ...row })), success: true, meta: {} };
  }

  async run() {
    const info = this.#database.prepare(this.#sql).run(...this.#parameters);
    return {
      success: true,
      meta: { changes: Number(info.changes), last_row_id: Number(info.lastInsertRowid) },
    };
  }
}

/** Small D1 stand-in backed by Node's built-in SQLite. It applies the real migrations. */
export class TestD1 {
  #sqlite;

  constructor() {
    this.#sqlite = new DatabaseSync(":memory:");
    for (const migration of loadMigrations()) this.#sqlite.exec(migration);
  }

  prepare(sql) {
    return new TestStatement(this.#sqlite, sql);
  }

  close() {
    this.#sqlite.close();
  }
}

export function makeEnv(overrides = {}) {
  return {
    APNS_BUNDLE_ID: "com.example.errandpulse",
    APNS_ENVIRONMENT: "sandbox",
    ...overrides,
  };
}

export function jsonRequest(method, path, body, headers = {}) {
  const init = { method, headers: { ...headers } };
  if (body !== undefined) {
    init.headers["content-type"] = "application/json";
    init.body = typeof body === "string" ? body : JSON.stringify(body);
  }
  return new Request(`https://push.example.test${path}`, init);
}

const keyPair = generateKeyPairSync("ec", {
  namedCurve: "prime256v1",
  privateKeyEncoding: { type: "pkcs8", format: "pem" },
  publicKeyEncoding: { type: "spki", format: "pem" },
});

export const TEST_PRIVATE_KEY = keyPair.privateKey;
export const TEST_PUBLIC_KEY = keyPair.publicKey;
export const TEST_TOKEN_A = "a".repeat(64);
export const TEST_TOKEN_B = "b".repeat(128);
export const TEST_TOKEN_C = "c".repeat(64);
export const TEST_TOKEN_D = "d".repeat(64);

export function decodeJwt(token) {
  const [headerPart, claimsPart, signaturePart] = token.split(".");
  return {
    header: JSON.parse(Buffer.from(headerPart, "base64url").toString("utf8")),
    claims: JSON.parse(Buffer.from(claimsPart, "base64url").toString("utf8")),
    signingInput: `${headerPart}.${claimsPart}`,
    signature: Buffer.from(signaturePart, "base64url"),
  };
}
