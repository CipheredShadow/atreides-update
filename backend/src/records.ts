import { Refusal, type Body, type Op, type OpResult, type RecordView } from "./protocol.ts";

export type Row = {
  id: string;
  kind: RecordView["kind"];
  author: string;
  root: string | null;
  rev: number;
  seq: number;
  at: number;
  deleted: number;
  audience: string | null;
  opens_on: number | null;
  body: string | null;
};

/** What [member] gets to see of a record, or null when they mustn't know of it. */
export function viewFor(row: Row, member: string, now: number): RecordView | null {
  const audience = row.audience === null ? undefined : (JSON.parse(row.audience) as string[]);
  if (audience && !audience.includes(member)) return null;
  const { id, kind, author, rev, seq, at } = row;
  const view: RecordView = { kind, id, author, rev, seq, at };
  if (audience) view.audience = audience;
  if (row.deleted) return { ...view, deleted: true };

  const body = JSON.parse(row.body!) as Body;
  const isClosed = row.opens_on !== null && row.opens_on > now && author !== member;
  if (!isClosed) return { ...view, body };
  // An answer to what is closed would give it away
  if (row.root !== null) return null;
  const { title, opensOn, writtenAt } = body;
  return { ...view, closed: true, body: { title: title!, opensOn: opensOn!, writtenAt: writtenAt!, text: "" } };
}

/** Changes records on behalf of a member. Runs in a transaction. */
export class Records {
  private readonly sql: SqlStorage;
  constructor(sql: SqlStorage) {
    this.sql = sql;
  }

  lastSeq(): number {
    return this.sql.exec<{ seq: number | null }>("SELECT MAX(seq) AS seq FROM records").one().seq ?? 0;
  }

  after(cursor: number, limit: number): Row[] {
    return this.sql.exec<Row>("SELECT * FROM records WHERE seq > ? ORDER BY seq LIMIT ?", cursor, limit).toArray();
  }

  get(id: string): Row | undefined {
    return this.sql.exec<Row>("SELECT * FROM records WHERE id = ?", id).toArray()[0];
  }

  /** @return what was changed, which includes what hangs on a comment that was deleted. */
  apply(op: Op, member: string, now: number): { result: OpResult; changed: Row[] } {
    const before = this.get(op.id);
    if (before && before.kind !== op.kind) throw new Refusal("invalid");
    // Says the same as when there is nothing, which would otherwise tell that there is
    if (before && !viewFor(before, member, now)) throw new Refusal("missing");
    const isShared = op.kind === "resolved" || op.kind === "pin";
    if (before && before.author !== member && !isShared) throw new Refusal("forbidden");
    const changed = op.type === "delete" ? this.delete(op, before, now) : this.put(op, before, member, now);
    const row = changed[0] ?? before!;
    return { result: { op: op.op, ok: true, rev: row.rev, seq: row.seq }, changed };
  }

  private delete(op: Op, before: Row | undefined, now: number): Row[] {
    if (op.kind === "member") throw new Refusal("forbidden");
    if (!before) throw new Refusal("missing");
    if (before.deleted) return [];
    const answers = this.sql
      .exec<Row>(
        "SELECT * FROM records WHERE root = ? AND deleted = 0 AND (root = ? OR json_extract(body, '$.target') = ?)",
        before.root ?? op.id,
        op.id,
        op.id,
      )
      .toArray();
    return [before, ...answers].map((row) =>
      this.save({ ...row, rev: row.rev + 1, at: now, deleted: 1, opens_on: null, body: null }),
    );
  }

  private put(op: Op, before: Row | undefined, member: string, now: number): Row[] {
    const body = op.body!;
    if (op.kind === "member") {
      if (!before || before.deleted) throw new Refusal("forbidden");
      // Who owns the Circle and who has left isn't theirs to write
      return [this.save({ ...before, rev: before.rev + 1, at: now, body: merge(before.body!, { name: body.name! }) })];
    }
    if (before?.deleted && op.kind === "comment") throw new Refusal("missing");
    if (before && op.kind === "comment") return this.editComment(before, body, op.rev ?? 0, now);

    const root = this.rootOf(op, member, now);
    const ownDate = typeof body.opensOn === "number" ? body.opensOn : null;
    const opensOn = Math.max(ownDate ?? 0, root?.opens_on ?? 0) || null;
    const audience = op.audience ? JSON.stringify([...new Set([member, ...op.audience])]) : (root?.audience ?? null);
    return [
      this.save({
        id: op.id,
        kind: op.kind,
        author: before?.author ?? member,
        root: root?.id ?? null,
        rev: (before?.rev ?? 0) + 1,
        seq: 0,
        at: now,
        deleted: 0,
        audience,
        // A shared record has no writer to keep it open for, and is only about something its writer can see
        opens_on: opensOn,
        body: JSON.stringify(body),
      }),
    ];
  }

  /** Who may read a comment and when it opens stays as it was sent, so nobody has to forget what they read. */
  private editComment(before: Row, body: Body, rev: number, now: number): Row[] {
    const old = JSON.parse(before.body!) as Body;
    const { text, link, mentions, isTheory } = body;
    const edited: Body = { ...old, text: text! };
    for (const [name, value] of Object.entries({ link, mentions, isTheory })) {
      if (value === undefined) delete edited[name];
      else edited[name] = value;
    }
    const isSame = JSON.stringify(sorted(edited)) === JSON.stringify(sorted(old));
    // Also what sending a new comment twice ends up as
    if (isSame) return [];
    if (rev !== before.rev) throw new Refusal("conflict");
    return [this.save({ ...before, rev: before.rev + 1, at: now, body: JSON.stringify({ ...edited, editedAt: now }) })];
  }

  /** The comment that started the conversation. What hangs on it is never open to more people, nor sooner. */
  private rootOf(op: Op, member: string, now: number): Row | null {
    const target = op.kind === "comment" ? op.body!.parentId : op.body!.target;
    if (typeof target !== "string") return null;
    const row = this.get(target);
    if (!row || row.deleted || row.kind !== "comment") throw new Refusal("missing");
    const view = viewFor(row, member, now);
    if (!view || view.closed) throw new Refusal("missing");
    if (row.root === null) return row;
    // Reactions can be to an answer, and go with the conversation it is in
    if (op.kind !== "reaction") throw new Refusal("invalid");
    return { ...row, id: row.root };
  }

  /** Gives what has opened a new number, so that everyone who was told it is closed gets to hear of it. */
  open(now: number): Row[] {
    return this.sql
      .exec<Row>("SELECT * FROM records WHERE opens_on <= ? ORDER BY seq", now)
      .toArray()
      .map((row) => this.save({ ...row, opens_on: null }));
  }

  nextOpening(): number | null {
    return this.sql.exec<{ at: number | null }>("SELECT MIN(opens_on) AS at FROM records WHERE opens_on > 0").one().at;
  }

  save(row: Row): Row {
    const saved = { ...row, seq: this.lastSeq() + 1 };
    this.sql.exec(
      "INSERT OR REPLACE INTO records (id, kind, author, root, rev, seq, at, deleted, audience, opens_on, body) " +
        "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
      saved.id,
      saved.kind,
      saved.author,
      saved.root,
      saved.rev,
      saved.seq,
      saved.at,
      saved.deleted,
      saved.audience,
      saved.opens_on,
      saved.body,
    );
    return saved;
  }
}

export const merge = (body: string, change: Body): string => JSON.stringify({ ...(JSON.parse(body) as Body), ...change });

function sorted(body: Body): [string, unknown][] {
  const { editedAt: _, ...rest } = body;
  return Object.entries(rest).sort(([a], [b]) => (a < b ? -1 : 1));
}
