/** Each entry takes the database from its index to the next version. Entries that were deployed never change. */
const MIGRATIONS = [
  `
  CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID;
  CREATE TABLE members (
    id TEXT PRIMARY KEY,
    is_owner INTEGER NOT NULL,
    is_active INTEGER NOT NULL
  ) WITHOUT ROWID;
  CREATE TABLE sessions (
    id TEXT PRIMARY KEY,
    token_hash TEXT NOT NULL UNIQUE,
    member_id TEXT NOT NULL REFERENCES members(id),
    device TEXT NOT NULL,
    created_at INTEGER NOT NULL
  ) WITHOUT ROWID;
  CREATE TABLE invites (
    id TEXT PRIMARY KEY,
    code_hash TEXT NOT NULL UNIQUE,
    member_id TEXT REFERENCES members(id),
    expires_at INTEGER NOT NULL
  ) WITHOUT ROWID;
  CREATE TABLE records (
    id TEXT PRIMARY KEY,
    kind TEXT NOT NULL,
    author TEXT NOT NULL REFERENCES members(id),
    root TEXT,
    rev INTEGER NOT NULL,
    seq INTEGER NOT NULL,
    at INTEGER NOT NULL,
    deleted INTEGER NOT NULL DEFAULT 0,
    audience TEXT,
    opens_on INTEGER,
    body TEXT
  ) WITHOUT ROWID;
  CREATE UNIQUE INDEX records_seq ON records(seq);
  CREATE INDEX records_root ON records(root) WHERE root IS NOT NULL;
  CREATE INDEX records_opens_on ON records(opens_on) WHERE opens_on IS NOT NULL;
  CREATE TABLE processed_ops (
    id TEXT PRIMARY KEY,
    member_id TEXT NOT NULL,
    result TEXT NOT NULL,
    at INTEGER NOT NULL
  ) WITHOUT ROWID;
  CREATE INDEX processed_ops_at ON processed_ops(at);
  `,
];

export function migrate(storage: DurableObjectStorage, migrations = MIGRATIONS) {
  const { sql } = storage;
  storage.transactionSync(() => {
    sql.exec("CREATE TABLE IF NOT EXISTS schema_version (version INTEGER NOT NULL)");
    const row = sql.exec<{ version: number }>("SELECT version FROM schema_version").toArray()[0];
    const version = row?.version ?? 0;
    if (version === migrations.length) return;
    if (version > migrations.length) throw new Error("The database is newer than this server");
    for (const migration of migrations.slice(version)) sql.exec(migration);
    sql.exec("DELETE FROM schema_version");
    sql.exec("INSERT INTO schema_version VALUES (?)", migrations.length);
    sql.exec("INSERT OR IGNORE INTO meta VALUES ('epoch', ?)", crypto.randomUUID());
  });
}
