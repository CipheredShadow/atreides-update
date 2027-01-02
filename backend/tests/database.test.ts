import assert from "node:assert/strict";
import { DatabaseSync } from "node:sqlite";
import { test } from "node:test";
import { migrate } from "../src/database.ts";

/** Just enough of the storage of a Durable Object over an ordinary database. */
function storageOver(database: DatabaseSync): any {
  const exec = (query: string, ...values: any[]) => {
    if (query.trim().includes(";\n")) database.exec(query);
    const rows = query.trim().includes(";\n") ? [] : database.prepare(query).all(...values);
    return { toArray: () => rows };
  };
  const transactionSync = (change: () => void) => {
    database.exec("BEGIN");
    try {
      change();
      database.exec("COMMIT");
    } catch (e) {
      database.exec("ROLLBACK");
      throw e;
    }
  };
  return { sql: { exec }, transactionSync };
}

const first = "CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);\n";
const second = "CREATE TABLE added (id TEXT);\nINSERT INTO added SELECT value FROM meta WHERE key = 'kept';\n";

test("an older database is brought up to date once, with what is in it", () => {
  const database = new DatabaseSync(":memory:");
  const storage = storageOver(database);
  migrate(storage, [first]);
  const epoch = database.prepare("SELECT value FROM meta WHERE key = 'epoch'").get();
  database.exec("INSERT INTO meta VALUES ('kept', 'yes')");
  migrate(storage, [first, second]);
  migrate(storage, [first, second]);
  assert.deepEqual(database.prepare("SELECT id FROM added").all().map((row) => row.id), ["yes"]);
  assert.deepEqual(database.prepare("SELECT value FROM meta WHERE key = 'epoch'").get(), epoch);
});

test("an update that fails leaves the database as it was, and a newer one is left alone", () => {
  const database = new DatabaseSync(":memory:");
  const storage = storageOver(database);
  migrate(storage, [first]);
  assert.throws(() => migrate(storage, [first, "CREATE TABLE added (id TEXT);\nnonsense;\n"]));
  assert.equal(database.prepare("SELECT version FROM schema_version").get()?.version, 1);
  assert.equal(database.prepare("SELECT name FROM sqlite_master WHERE name = 'added'").get(), undefined);
  migrate(storage, [first, second]);
  assert.throws(() => migrate(storage, [first]), /newer/);
});
