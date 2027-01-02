import assert from "node:assert/strict";
import { writeFileSync } from "node:fs";
import { join } from "node:path";
import { after, test } from "node:test";
import { Client, comment, until } from "./support/client.ts";
import { Server } from "./support/server.ts";

const server = await Server.start();
after(() => server.dispose());

/** What everyone should agree on, without what only some may see. */
const shared = (client: Client) =>
  [...client.records.values()]
    .filter((record) => !record.audience && !record.closed)
    .map(({ id, rev, seq, body }) => ({ id, rev, seq, body }))
    .sort((one, other) => (one.id < other.id ? -1 : 1));

test("five phones share one Circle", async () => {
  const measured: Record<string, unknown> = {};
  const latencies: number[] = [];

  const a = await Client.owner(server, "A");
  const others: Client[] = [];
  for (const name of ["B", "C", "D", "E"]) others.push(await a.invite(name));
  const [b, c, d, e] = others as [Client, Client, Client, Client];
  const all = [a, b, c, d, e];
  await Promise.all(all.map((client) => client.connect()));

  /** Sends it from one phone and waits for it on [to]. */
  const deliver = async (from: Client, op: any, to = all.filter((client) => client !== from && client.isSynced)) => {
    const start = performance.now();
    from.queue(op);
    const isNew = (client: Client) => (client.arrivals.get(op.id) ?? 0) >= start;
    await until(() => to.every(isNew), `${op.kind} on every phone`);
    latencies.push(...to.map((client) => client.arrivals.get(op.id)! - start));
  };

  await deliver(a, a.share("Shadow Slave", "Give it until chapter 20"));
  const thought = comment("Shadow Slave", "The spell is hiding something");
  await deliver(b, thought);
  await deliver(c, comment("Shadow Slave", "It is", { parentId: thought.id }));
  await deliver(d, d.reaction(thought.id, "Fire"));

  // E goes offline, and writes while the others go on
  await e.disconnect();
  const offline = [comment("Shadow Slave", "Written on a train"), e.reading("Shadow Slave", 12), e.reaction(thought.id)];
  offline.forEach((op) => e.queue(op));
  const secret = comment("Shadow Slave", "Not a word to E", {}, [b.id]);
  await deliver(a, secret, [b]);
  for (let i = 0; i < 20; i++) await deliver(i % 2 ? a : b, comment("Shadow Slave", `While E is away ${i}`));
  await deliver(b, { type: "delete", kind: "comment", id: thought.id });

  const back = performance.now();
  await e.connect();
  measured.reconnectMs = performance.now() - back;
  await until(() => e.outbox.length === 0, "E's changes to be sent");
  measured.reconnectAndSendMs = performance.now() - back;
  // What E reacted to was deleted meanwhile, which E is told instead of losing it silently
  assert.equal(e.results.filter((result) => !result.ok).length, 1);
  await until(() => all.every((client) => client.cursor === a.cursor || client.cursor === e.cursor), "the same state");
  const marker = comment("Shadow Slave", "All here");
  await deliver(c, marker);
  for (const client of all) assert.deepEqual(shared(client), shared(a), client.name);

  // An answer that got lost makes a phone send again what was done
  const again = { op: "", type: "put", ...comment("Shadow Slave", "Only once") };
  const sent = c.queue({ ...again, op: undefined, ...{ op: crypto.randomUUID() } });
  const firstAnswer = await c.result(sent.op);
  const count = c.results.length;
  c.sendRaw({ t: "ops", ops: [sent, sent] });
  await until(() => c.results.length === count + 2, "the same answer twice");
  assert.deepEqual(c.results.slice(-2), [firstAnswer, firstAnswer]);
  // The same words under another operation, as after clearing what was waiting
  assert.deepEqual(await c.do({ ...sent, op: crypto.randomUUID() }).then((r: any) => r.seq), (firstAnswer as any).seq);

  // All at the same moment, on the one thing everyone may change
  const question = comment("Shadow Slave", "Settled?");
  await deliver(a, question);
  const settle = (isResolved: boolean) => ({
    kind: "resolved",
    id: `resolved/${question.id}`,
    body: { target: question.id, isResolved },
  });
  await Promise.all(all.map((client, i) => client.do(settle(i % 2 === 0))));
  await deliver(d, comment("Shadow Slave", "After the clash"));
  for (const client of all) assert.deepEqual(shared(client), shared(a), client.name);

  // Everyone busy: forty changes each, as fast as they go
  const rowsBefore = await server.rows();
  const bytesBefore = all.map((client) => client.bytesIn + client.bytesOut);
  const busy = performance.now();
  const burst = all.flatMap((client) =>
    Array.from({ length: 40 }, (_, i) => client.queue(comment("Busy", `${client.name} ${i}`))),
  );
  await until(() => all.every((client) => burst.every((op) => client.records.has(op.id))), "all 200", 20_000);
  measured.busy = {
    changes: burst.length,
    deliveries: burst.length * 5,
    ms: performance.now() - busy,
    bytes: all.reduce((sum, client, i) => sum + client.bytesIn + client.bytesOut - bytesBefore[i]!, 0),
  };
  const rows = await server.rows();
  measured.rowsPerChange = {
    read: (rows.read - rowsBefore.read) / burst.length,
    written: (rows.written - rowsBefore.written) / burst.length,
  };

  // The process ends, and another one starts from what was stored
  const beforeRestart = shared(a);
  await server.restart();
  await until(() => all.every((client) => client.closeCode !== 0), "the connections to drop");
  await Promise.all(all.map((client) => client.connect()));
  await deliver(a, comment("Shadow Slave", "After the restart"));
  const survived = new Map(shared(a).map((record) => [record.id, record]));
  for (const record of beforeRestart) assert.deepEqual(survived.get(record.id), record);

  // D has to go
  const removal = await server.request("DELETE", `members/${d.id}`, { token: a.token });
  assert.equal(removal.status, 204);
  await until(() => d.closeCode === 4001, "D to be signed out");
  await assert.rejects(d.connect(), /refused/);
  await deliver(b, comment("Shadow Slave", "Without D"), [a, c, e]);
  assert.ok(!JSON.stringify(d.messages).includes("Without D"));

  // A phone with nothing on it ends up with the same as those that were there all along
  const { body: invite } = await server.request("POST", "invites", { token: a.token, body: { member: c.id } });
  const fresh = await Client.join(server, invite.code, "C");
  const start = performance.now();
  await fresh.connect();
  measured.firstSync = { ms: performance.now() - start, records: fresh.records.size, bytes: fresh.bytesIn };
  for (const client of [b, c, e, fresh]) assert.deepEqual(shared(client), shared(a), client.name);

  for (const client of [c, d, e, fresh]) assert.ok(!JSON.stringify(client.messages).includes("Not a word to E"));
  const texts = shared(a).map((record) => record.body?.text).filter(Boolean);
  measured.duplicates = texts.length - new Set(texts).size;
  measured.lost = burst.filter((op) => !a.records.has(op.id)).length;
  assert.equal(measured.duplicates, 0);
  assert.equal(measured.lost, 0);

  latencies.sort((one, other) => one - other);
  const at = (part: number) => latencies[Math.floor((latencies.length - 1) * part)]!;
  measured.deliveryMs = { count: latencies.length, median: at(0.5), p95: at(0.95), worst: at(1) };
  assert.ok(at(0.95) < 1000);

  const report = JSON.stringify(measured, (_, value) => (typeof value === "number" ? Math.round(value * 10) / 10 : value), 2);
  writeFileSync(join(import.meta.dirname, "..", "dist-measured.json"), report);
  console.log(report);
});
