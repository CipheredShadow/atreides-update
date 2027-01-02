import { DurableObject } from "cloudflare:workers";
import { bearer, hash, newCode, newToken } from "./auth.ts";
import { migrate } from "./database.ts";
import type { Env } from "./index.ts";
import {
  LIMITS,
  PROTOCOL,
  Refusal,
  type ErrorCode,
  type Op,
  type OpResult,
  type RecordView,
  type ServerMessage,
} from "./protocol.ts";
import { Records, merge, viewFor, type Row } from "./records.ts";
import { checkDevice, checkName, checkOp } from "./validation.ts";

const DAY = 24 * 60 * 60 * 1000;
const KEEP_OPS_FOR = 30 * DAY;

/** Codes of its own for the app to tell a lost connection from one it mustn't make again. */
const CLOSE = { signedOut: 4001, version: 4002, replaced: 4003 } as const;

const STATUS: Partial<Record<ErrorCode, number>> = {
  unauthorized: 401,
  forbidden: 403,
  code_invalid: 403,
  missing: 404,
  already_set_up: 409,
  circle_full: 409,
  too_large: 413,
  rate_limited: 429,
  unavailable: 503,
  storage_full: 507,
};

type Session = { id: string; member_id: string; is_owner: number };
type Attachment = { session: string; member: string; isSynced: boolean };
type Bucket = { left: number; at: number };

/** The one Circle there is: its members, what they share, and their open connections. */
export class CircleRoom extends DurableObject<Env> {
  private readonly records: Records;
  private readonly sql: SqlStorage;
  /** Kept in memory only, as a pause long enough to forget them has also refilled them. */
  private readonly buckets = new Map<string, Bucket>();
  private readonly failures = new Map<string, number[]>();

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    this.records = new Records(this.sql);
    migrate(ctx.storage);
  }

  override async fetch(request: Request): Promise<Response> {
    try {
      return await this.route(request);
    } catch (e) {
      const code = codeOf(e);
      return Response.json({ code }, { status: STATUS[code] ?? 400 });
    }
  }

  private async route(request: Request): Promise<Response> {
    const url = new URL(request.url);
    const [, , resource = "", id = ""] = url.pathname.split("/");
    const route = `${request.method} ${resource}${id && "/*"}`;
    const caller = request.headers.get("CF-Connecting-IP") ?? "";

    if (route === "POST setup" || route === "POST join") {
      this.checkFailures(caller);
      try {
        return Response.json(await (resource === "setup" ? this.setUp(request) : this.join(request)));
      } catch (e) {
        if (e instanceof Refusal && e.code === "code_invalid") this.countFailure(caller);
        throw e;
      }
    }

    const session = await this.authenticate(request);
    const isOwner = session.is_owner === 1;
    switch (route) {
      case "GET sync":
        return this.openSocket(request, session);
      case "GET devices":
        return Response.json({ devices: this.devices(session), invites: isOwner ? this.invites() : [] });
      case "DELETE devices/*":
        return this.signOutDevice(session, id);
      case "POST logout":
        return this.signOutDevice(session, session.id);
      case "POST leave":
        if (isOwner) throw new Refusal("forbidden");
        this.deactivate(session.member_id);
        return new Response(null, { status: 204 });
    }

    if (!isOwner) throw new Refusal("forbidden");
    switch (route) {
      case "POST invites":
        return Response.json(await this.invite(request));
      case "DELETE invites/*":
        this.sql.exec("DELETE FROM invites WHERE id = ?", id);
        return new Response(null, { status: 204 });
      case "DELETE members/*":
        if (id === session.member_id) throw new Refusal("forbidden");
        this.deactivate(id);
        return new Response(null, { status: 204 });
    }
    throw new Refusal("missing");
  }

  // Joining

  /**
   * Makes the first member, who owns the Circle. The key works once. Whoever runs the server can set another one, which
   * lets an owner back in who lost every device.
   */
  private async setUp(request: Request) {
    const body = await readBody(request);
    const [name, device] = [checkName(body.name), checkDevice(body.device)];
    const key = this.env.SETUP_KEY ?? "";
    // A short one could be guessed
    if (key.length < 16 || typeof body.key !== "string") throw new Refusal("code_invalid");
    const [given, expected] = await Promise.all([hash(body.key), hash(key)]);
    if (given !== expected) throw new Refusal("code_invalid");
    const { token, tokenHash } = await freshToken();

    return this.write(() => {
      const used = this.sql.exec<{ value: string }>("SELECT value FROM meta WHERE key = 'used_key'").toArray()[0];
      if (used?.value === expected) throw new Refusal("already_set_up");
      this.sql.exec("INSERT OR REPLACE INTO meta VALUES ('used_key', ?)", expected);
      const owner = this.sql.exec<{ id: string }>("SELECT id FROM members WHERE is_owner = 1").toArray()[0];
      if (owner) this.endSessions("member_id = ?", owner.id);
      const member = owner?.id ?? this.addMember(name, true);
      this.addSession(tokenHash, member, device);
      return { token, member };
    });
  }

  private async join(request: Request) {
    const body = await readBody(request);
    const [name, device] = [checkName(body.name), checkDevice(body.device)];
    if (typeof body.code !== "string") throw new Refusal("code_invalid");
    const codeHash = await hash(body.code.toUpperCase().replaceAll(/[^A-Z0-9]/g, ""));
    const { token, tokenHash } = await freshToken();

    return this.write(() => {
      const invite = this.sql
        .exec<{ id: string; member_id: string | null }>(
          "SELECT id, member_id FROM invites WHERE code_hash = ? AND expires_at > ?",
          codeHash,
          Date.now(),
        )
        .toArray()[0];
      if (!invite) throw new Refusal("code_invalid");
      const known = invite.member_id;
      if (!known || !this.isActive(known)) this.checkForRoom();
      this.sql.exec("DELETE FROM invites WHERE id = ?", invite.id);
      if (known && !this.isActive(known)) {
        this.sql.exec("UPDATE members SET is_active = 1 WHERE id = ?", known);
        this.changeMember(known, { isActive: true });
      }
      const member = known ?? this.addMember(name, false);
      this.addSession(tokenHash, member, device);
      return { token, member };
    });
  }

  private async invite(request: Request) {
    const body = await readBody(request);
    const member = body.member ?? null;
    if (member !== null && typeof member !== "string") throw new Refusal("invalid");
    const code = newCode();
    const codeHash = await hash(code);

    return this.write(() => {
      const now = Date.now();
      this.sql.exec("DELETE FROM invites WHERE expires_at <= ?", now);
      if (member === null) {
        this.checkForRoom();
      } else {
        const known = this.sql.exec("SELECT id FROM members WHERE id = ?", member).toArray()[0];
        if (!known) throw new Refusal("missing");
        this.sql.exec("DELETE FROM invites WHERE member_id = ?", member);
      }
      const waiting = this.sql.exec<{ count: number }>("SELECT COUNT(*) AS count FROM invites").one().count;
      if (waiting >= LIMITS.members * 2) throw new Refusal("rate_limited");
      const invite = { id: crypto.randomUUID(), expiresAt: now + LIMITS.inviteDays * DAY };
      this.sql.exec("INSERT INTO invites VALUES (?, ?, ?, ?)", invite.id, codeHash, member, invite.expiresAt);
      return { ...invite, code };
    });
  }

  private checkForRoom() {
    const active = this.sql.exec<{ count: number }>("SELECT COUNT(*) AS count FROM members WHERE is_active = 1").one();
    if (active.count >= LIMITS.members) throw new Refusal("circle_full");
  }

  private addMember(name: string, isOwner: boolean): string {
    const id = crypto.randomUUID();
    this.sql.exec("INSERT INTO members VALUES (?, ?, 1)", id, Number(isOwner));
    const row = this.records.save({
      id,
      kind: "member",
      author: id,
      root: null,
      rev: 1,
      seq: 0,
      at: Date.now(),
      deleted: 0,
      audience: null,
      opens_on: null,
      body: JSON.stringify({ name, isOwner, isActive: true }),
    });
    this.broadcast([row]);
    return id;
  }

  private changeMember(id: string, change: { isActive: boolean }) {
    const row = this.records.get(id)!;
    const body = merge(row.body!, change);
    this.broadcast([this.records.save({ ...row, rev: row.rev + 1, at: Date.now(), body })]);
  }

  private isActive(id: string): boolean {
    return this.sql.exec("SELECT id FROM members WHERE id = ? AND is_active = 1", id).toArray().length > 0;
  }

  /** What they shared stays, with their name on it. */
  private deactivate(id: string) {
    this.write(() => {
      if (!this.isActive(id)) throw new Refusal("missing");
      this.sql.exec("UPDATE members SET is_active = 0 WHERE id = ?", id);
      this.sql.exec("DELETE FROM invites WHERE member_id = ?", id);
      this.endSessions("member_id = ?", id);
      this.changeMember(id, { isActive: false });
    });
  }

  // Sessions

  private async authenticate(request: Request): Promise<Session> {
    const token = bearer(request);
    if (!token) throw new Refusal("unauthorized");
    const tokenHash = await hash(token);
    const session = this.sql
      .exec<Session>(
        "SELECT sessions.id, member_id, is_owner FROM sessions JOIN members ON members.id = member_id " +
          "WHERE token_hash = ?",
        tokenHash,
      )
      .toArray()[0];
    if (!session) throw new Refusal("unauthorized");
    return session;
  }

  private addSession(tokenHash: string, member: string, device: string) {
    this.sql.exec("INSERT INTO sessions VALUES (?, ?, ?, ?, ?)", crypto.randomUUID(), tokenHash, member, device, Date.now());
  }

  private endSessions(where: "id = ?" | "member_id = ?", value: string) {
    const ended = this.sql.exec<{ id: string }>(`DELETE FROM sessions WHERE ${where} RETURNING id`, value).toArray();
    for (const { id } of ended) {
      for (const socket of this.ctx.getWebSockets(id)) socket.close(CLOSE.signedOut, "Signed out");
    }
  }

  private devices(session: Session) {
    const columns = "SELECT id, member_id AS member, device, created_at AS since FROM sessions";
    const rows = session.is_owner
      ? this.sql.exec(`${columns} ORDER BY created_at`)
      : this.sql.exec(`${columns} WHERE member_id = ? ORDER BY created_at`, session.member_id);
    return rows.toArray().map((row) => ({ ...row, isThis: row.id === session.id }));
  }

  private invites() {
    return this.sql
      .exec("SELECT id, member_id AS member, expires_at AS expiresAt FROM invites WHERE expires_at > ?", Date.now())
      .toArray();
  }

  private signOutDevice(session: Session, id: string): Response {
    this.write(() => {
      const device = this.sql.exec<{ member_id: string }>("SELECT member_id FROM sessions WHERE id = ?", id).toArray()[0];
      if (!device) throw new Refusal("missing");
      if (!session.is_owner && device.member_id !== session.member_id) throw new Refusal("missing");
      this.endSessions("id = ?", id);
    });
    return new Response(null, { status: 204 });
  }

  private checkFailures(caller: string) {
    const since = Date.now() - LIMITS.failedKeyMinutes * 60 * 1000;
    const recent = (this.failures.get(caller) ?? []).filter((at) => at > since);
    if (recent.length === 0) this.failures.delete(caller);
    if (recent.length >= LIMITS.failedKeys) throw new Refusal("rate_limited");
  }

  private countFailure(caller: string) {
    // So that guesses from many addresses can't fill the memory
    if (this.failures.size > 1000) this.failures.clear();
    const recent = (this.failures.get(caller) ?? []).slice(-LIMITS.failedKeys);
    this.failures.set(caller, [...recent, Date.now()]);
  }

  // Syncing

  private openSocket(request: Request, session: Session): Response {
    if (request.headers.get("Upgrade")?.toLowerCase() !== "websocket") throw new Refusal("invalid");
    // A phone that changed networks leaves a connection behind that nobody reads
    for (const old of this.ctx.getWebSockets(session.id)) old.close(CLOSE.replaced, "Connected again");
    const { 0: client, 1: server } = new WebSocketPair();
    this.ctx.acceptWebSocket(server, [session.id]);
    attach(server, { session: session.id, member: session.member_id, isSynced: false });
    return new Response(null, { status: 101, webSocket: client });
  }

  override webSocketMessage(socket: WebSocket, message: string | ArrayBuffer) {
    try {
      this.receive(socket, message);
    } catch (e) {
      const code = codeOf(e);
      send(socket, { t: "error", code });
      if (code === "unauthorized") socket.close(CLOSE.signedOut, "Signed out");
      if (code === "version") socket.close(CLOSE.version, "Another version");
      if (code === "too_large") socket.close(1009, "Too large");
    }
  }

  override webSocketClose(socket: WebSocket) {
    socket.close();
  }

  override webSocketError(socket: WebSocket) {
    socket.close();
  }

  private receive(socket: WebSocket, message: string | ArrayBuffer) {
    if (typeof message !== "string") throw new Refusal("invalid");
    if (new TextEncoder().encode(message).byteLength > LIMITS.messageBytes) throw new Refusal("too_large");
    const attachment = socket.deserializeAttachment() as Attachment;
    const session = this.sql.exec("SELECT id FROM sessions WHERE id = ?", attachment.session).toArray()[0];
    if (!session) throw new Refusal("unauthorized");

    const content = parse(message);
    if (content.t === "hello") this.catchUp(socket, attachment, content);
    else if (content.t === "ops" && attachment.isSynced) this.applyAll(socket, attachment.member, content.ops);
    else throw new Refusal("invalid");
  }

  /** In one go, so that nothing new can be sent before all that came before it. */
  private catchUp(socket: WebSocket, attachment: Attachment, hello: Record<string, unknown>) {
    if (hello.v !== PROTOCOL) throw new Refusal("version");
    const epoch = this.sql.exec<{ value: string }>("SELECT value FROM meta WHERE key = 'epoch'").one().value;
    const asked = Number.isSafeInteger(hello.cursor) ? (hello.cursor as number) : 0;
    const isKnown = hello.epoch === epoch && asked >= 0 && asked <= this.records.lastSeq();
    const now = Date.now();
    send(socket, { t: "ready", v: PROTOCOL, epoch, me: attachment.member, now, reset: !isKnown });

    let cursor = isKnown ? asked : 0;
    while (true) {
      const rows = this.records.after(cursor, LIMITS.recordsPerMessage);
      if (rows.length === 0) break;
      // Moves past what is kept from them too, or they would ask for it again and again
      cursor = rows.at(-1)!.seq;
      const records = rows.map((row) => viewFor(row, attachment.member, now)).filter((view) => view !== null);
      send(socket, { t: "records", records, cursor });
    }
    attach(socket, { ...attachment, isSynced: true });
    send(socket, { t: "synced", cursor });
  }

  private applyAll(socket: WebSocket, member: string, ops: unknown) {
    if (!Array.isArray(ops) || ops.length === 0 || ops.length > LIMITS.opsPerMessage) throw new Refusal("invalid");
    const retryAfter = this.takeFromBucket(member, ops.length);
    if (retryAfter > 0) return send(socket, { t: "error", code: "rate_limited", retryAfter });

    const now = Date.now();
    const changed: Row[] = [];
    // Nothing is sent before it is saved: what leaves a Durable Object waits for its storage
    const results = this.write(() => {
      this.sql.exec("DELETE FROM processed_ops WHERE at < ?", now - KEEP_OPS_FOR);
      return ops.map((value) => this.applyOne(value, member, now, changed));
    });
    this.broadcast(changed, now);
    send(socket, { t: "ack", results });
    if (changed.some((row) => row.opens_on !== null)) this.scheduleOpening();
  }

  private applyOne(value: unknown, member: string, now: number, changed: Row[]): OpResult {
    const id = (value as { op?: unknown } | null)?.op;
    let op: Op;
    try {
      op = checkOp(value, member);
    } catch (e) {
      // Without an id there is no operation to answer
      if (e instanceof Refusal && typeof id === "string") return { op: id.slice(0, 36), ok: false, code: e.code };
      throw e;
    }
    const done = this.sql
      .exec<{ result: string }>("SELECT result FROM processed_ops WHERE id = ? AND member_id = ?", op.op, member)
      .toArray()[0];
    if (done) return JSON.parse(done.result) as OpResult;

    let result: OpResult;
    try {
      const applied = this.records.apply(op, member, now);
      changed.push(...applied.changed);
      result = applied.result;
    } catch (e) {
      if (!(e instanceof Refusal)) throw e;
      result = { op: op.op, ok: false, code: e.code };
    }
    this.sql.exec("INSERT OR REPLACE INTO processed_ops VALUES (?, ?, ?, ?)", op.op, member, JSON.stringify(result), now);
    return result;
  }

  private takeFromBucket(member: string, count: number): number {
    const now = Date.now();
    const bucket = this.buckets.get(member) ?? { left: LIMITS.opBurst, at: now };
    const left = Math.min(LIMITS.opBurst, bucket.left + ((now - bucket.at) / 1000) * LIMITS.opsPerSecond);
    const isEnough = left >= count;
    this.buckets.set(member, { left: isEnough ? left - count : left, at: now });
    return isEnough ? 0 : Math.ceil((count - left) / LIMITS.opsPerSecond);
  }

  private broadcast(rows: Row[], now = Date.now()) {
    if (rows.length === 0) return;
    const cursor = rows.at(-1)!.seq;
    for (const socket of this.ctx.getWebSockets()) {
      const attachment = socket.deserializeAttachment() as Attachment;
      if (!attachment.isSynced) continue;
      const records: RecordView[] = rows.map((row) => viewFor(row, attachment.member, now)).filter((view) => view !== null);
      if (records.length > 0) send(socket, { t: "records", records, cursor });
    }
  }

  override alarm() {
    const now = Date.now();
    this.broadcast(this.write(() => this.records.open(now)), now);
    this.scheduleOpening();
  }

  private scheduleOpening() {
    const next = this.records.nextOpening();
    if (next !== null) this.ctx.waitUntil(this.ctx.storage.setAlarm(next));
  }

  private write<T>(change: () => T): T {
    return this.ctx.storage.transactionSync(change);
  }
}

const attach = (socket: WebSocket, attachment: Attachment) => socket.serializeAttachment(attachment);

function send(socket: WebSocket, message: ServerMessage) {
  try {
    socket.send(JSON.stringify(message));
  } catch {
    // Already gone. It asks for what it missed when it is back.
  }
}

function parse(message: string): Record<string, unknown> {
  try {
    const content: unknown = JSON.parse(message);
    if (typeof content === "object" && content !== null) return content as Record<string, unknown>;
  } catch {
    // Refused below
  }
  throw new Refusal("invalid");
}

async function readBody(request: Request): Promise<Record<string, unknown>> {
  const text = await request.text();
  if (text.length > 4096) throw new Refusal("too_large");
  return parse(text);
}

async function freshToken() {
  const token = newToken();
  return { token, tokenHash: await hash(token) };
}

/** Says what went wrong without repeating anything a member wrote. */
function codeOf(e: unknown): ErrorCode {
  if (e instanceof Refusal) return e.code;
  const isFull = e instanceof Error && e.message.includes("SQLITE_FULL");
  console.error(isFull ? "The storage is full" : "Failed", e instanceof Error ? e.name : "");
  return isFull ? "storage_full" : "unavailable";
}
