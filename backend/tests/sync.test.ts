import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { after, before, test } from "node:test";
import { Client, comment, novel, until } from "./support/client.ts";
import { Server } from "./support/server.ts";

let server: Server;
let [ana, ben, cas]: Client[] = [];
before(async () => {
  server = await Server.start();
  ana = await Client.owner(server, "Ana");
  ben = await ana.invite("Ben");
  cas = await ana.invite("Cas");
  await Promise.all([ana.connect(), ben.connect(), cas.connect()]);
});
after(() => server.dispose());

/** Everything that was sent to [client], to look for what mustn't be in it. */
const heard = (client: Client) => JSON.stringify(client.messages);
const settled = async (...clients: Client[]) => {
  const marker = comment("A", "marker");
  await ana.do(marker);
  await until(() => clients.every((client) => client.records.has(marker.id)), "everyone to have all");
};

test("a comment for one friend never reaches another, and leaves no gap", async () => {
  const secret = comment("A", "Only for Ben", {}, [ben.id]);
  assert.ok((await ana.do(secret)).ok);
  const reply = comment("A", "Ben answers", { parentId: secret.id });
  assert.ok((await ben.do(reply)).ok);
  await settled(ben, cas);
  assert.equal(ben.records.get(secret.id)?.body?.text, "Only for Ben");
  assert.equal(ana.records.get(reply.id)?.body?.text, "Ben answers");
  assert.ok(!heard(cas).includes(secret.id) && !heard(cas).includes("Ben answers"));

  // Guessing its id gives nothing away either
  const answer = await cas.do(comment("A", "I know", { parentId: secret.id }));
  const nothing = await cas.do(comment("A", "I know", { parentId: randomUUID() }));
  assert.deepEqual({ ...answer, op: "" }, { ...nothing, op: "" });
  assert.equal((await cas.do(cas.reaction(secret.id)) as any).code, "missing");

  await cas.disconnect();
  await ana.do(comment("A", "Also only for Ben", {}, [ben.id]));
  await cas.connect();
  assert.equal(cas.cursor, ben.cursor);
  await ana.do({ type: "delete", kind: "comment", id: secret.id });
  await until(() => !ben.records.has(secret.id) && !ben.records.has(reply.id), "the conversation to go");
  await settled(cas);
  assert.ok(!heard(cas).includes(secret.id));
});

test("a comment with a date says nothing until then, and opens by itself", async () => {
  const opensOn = Date.now() + 1500;
  const capsule = comment("A", "Surprise", { opensOn, link: "https://example.com/hint" });
  await ana.do(capsule);
  const reply = comment("A", "My own addition", { parentId: capsule.id });
  await ana.do(reply);
  await until(() => ben.records.has(capsule.id), "the closed comment");
  assert.equal(ben.records.get(capsule.id)?.closed, true);
  assert.ok(!/Surprise|hint|My own addition/.test(heard(ben)));
  assert.equal((await ben.do(comment("A", "What is it?", { parentId: capsule.id })) as any).code, "missing");

  await cas.disconnect();
  await until(() => ben.records.get(capsule.id)?.body?.text === "Surprise", "the date");
  assert.ok(Date.now() >= opensOn);
  await until(() => ben.records.has(reply.id), "the answer to it");
  await cas.connect();
  assert.equal(cas.records.get(capsule.id)?.body?.text, "Surprise");
  assert.ok(cas.records.has(reply.id));
});

test("an answer can open later than what it answers, never sooner", async () => {
  const first = comment("A", "Open");
  await ana.do(first);
  const later = comment("A", "Not yet", { parentId: first.id, opensOn: Date.now() + 60_000 });
  await ben.do(later);
  await settled(cas);
  assert.ok(cas.records.has(first.id) && !heard(cas).includes("Not yet"));
});

test("only its author changes a comment", async () => {
  const words = comment("A", "Mine");
  const { rev } = (await ana.do(words)) as { rev: number };
  const change = { ...words, rev, body: { ...words.body, text: "Changed" } };
  assert.equal((await ben.do(change) as any).code, "forbidden");
  assert.equal((await ben.do({ type: "delete", kind: "comment", id: words.id }) as any).code, "forbidden");
  assert.equal((await ben.do({ ...ana.share("A", "In her name") }) as any).code, "invalid");
  assert.equal((await ben.do({ kind: "member", id: ana.id, body: { name: "Not Ana" } }) as any).code, "invalid");
  assert.ok((await ana.do(change)).ok);
  await until(() => ben.records.get(words.id)?.body?.text === "Changed", "the change");

  // From a phone that hadn't heard of the change
  const late = { ...words, rev, body: { ...words.body, text: "Overwritten" } };
  assert.equal((await ana.do(late) as any).code, "conflict");
});

test("who may read a comment and when it opens stays as it was sent", async () => {
  const words = comment("A", "For Ben", {}, [ben.id]);
  const { rev } = (await ana.do(words)) as { rev: number };
  await ana.do({ ...words, rev, audience: [cas.id], body: { ...words.body, text: "For Ben still", opensOn: 1 } });
  await until(() => ben.records.get(words.id)?.body?.text === "For Ben still", "the change");
  await settled(cas);
  assert.ok(!heard(cas).includes("For Ben"));
  assert.equal(ben.records.get(words.id)?.body?.opensOn, undefined);
});

test("an old change that arrives again doesn't undo a newer one", async () => {
  const { op, ...old } = ana.queue(ana.share("B", "First words"));
  await ana.result(op);
  await ana.do(ana.share("B", "Better words"));
  const count = ana.results.length;
  ana.sendRaw({ t: "ops", ops: [{ op, ...old }] });
  await until(() => ana.results.length > count, "an answer");
  await settled(ben);
  assert.equal(ben.records.get(old.id)?.body?.note, "Better words");
});

test("anyone settles a conversation or opens it again", async () => {
  const words = comment("A", "Question");
  await ana.do(words);
  const settle = (isResolved: boolean) => ({
    kind: "resolved",
    id: `resolved/${words.id}`,
    body: { target: words.id, isResolved },
  });
  assert.ok((await ben.do(settle(true))).ok);
  assert.ok((await cas.do(settle(false))).ok);
  await until(() => ana.records.get(`resolved/${words.id}`)?.body?.isResolved === false, "it to be open again");
});

test("a reaction can be taken back, and goes with the answer it was about", async () => {
  const words = comment("A", "Words");
  await ana.do(words);
  const reply = comment("A", "Reply", { parentId: words.id });
  await ben.do(reply);
  const reaction = cas.reaction(reply.id);
  await cas.do(reaction);
  await cas.do({ type: "delete", kind: "reaction", id: reaction.id });
  await until(() => !ana.records.has(reaction.id), "it to be taken back");
  assert.ok((await cas.do(cas.reaction(reply.id, "Fire"))).ok);
  await until(() => ana.records.has(reaction.id), "the other reaction");
  await ben.do({ type: "delete", kind: "comment", id: reply.id });
  await until(() => !ana.records.has(reaction.id), "it to go too");
  assert.ok(ana.records.has(words.id));
});

test("what can't be right is refused, and the rest goes through", async () => {
  const good = comment("A", "Good");
  const bad = [
    comment("A", ""),
    comment("A", "x".repeat(4001)),
    comment("A", "Link", { link: "javascript:alert(1)" }),
    comment("A", "Link", { link: "http://example.com" }),
    comment("A", "Link", { link: "https://user:secret@example.com" }),
    comment("A", "Anchor", { anchor: { chapterName: "1", chapterNumber: 1, progress: -1 } }),
    { ...comment("A", "Id"), id: "../members" },
    { kind: "pin", id: `pin/${"a".repeat(64)}`, body: { title: { ...novel("A"), cover: "file:///x" }, isPinned: true } },
    { kind: "invented", id: randomUUID(), body: {} },
  ];
  for (const op of bad) assert.equal((await ben.do(op) as any).code, "invalid", JSON.stringify(op).slice(0, 200));
  assert.ok((await ben.do(good)).ok);
  const unknown = comment("A", "Extra", { path: "/storage/emulated/0/Books" });
  await ben.do(unknown);
  await until(() => ana.records.has(unknown.id), "the comment");
  assert.ok(!heard(ana).includes("/storage/"));
});

test("text that looks like code is only text", async () => {
  const words = comment("A", `'); DROP TABLE records; -- <script>alert("x")</script>`);
  await ben.do(words);
  await until(() => ana.records.has(words.id), "the comment");
  assert.equal(ana.records.get(words.id)?.body?.text, words.body.text);
});

test("nonsense doesn't bring the room down", async () => {
  for (const content of ["not json", "null", "[]", '{"t":"ops"}', '{"t":"ops","ops":[null]}', '{"t":"what"}']) {
    const before = cas.messages.length;
    cas.sendRaw(content);
    await until(() => cas.messages.length > before, "an answer");
    assert.deepEqual(cas.messages.at(-1), { t: "error", code: "invalid" });
  }
  assert.ok((await cas.do(comment("A", "Still works"))).ok);
});

test("a message that is too large ends the connection, and the next one works", async () => {
  cas.sendRaw("x".repeat(65 * 1024));
  await until(() => cas.closeCode === 1009, "the end");
  await cas.connect();
  assert.ok(cas.isSynced);
});

test("another version of the protocol is told so", async () => {
  cas.sendRaw({ t: "hello", v: 99, cursor: 0, epoch: "" });
  await until(() => cas.closeCode === 4002, "the end");
  await cas.connect();
});

test("a phone with a cursor from another database starts over", async () => {
  const all = new Map(cas.records);
  await cas.disconnect();
  cas.epoch = "another";
  cas.records.set("leftover", {} as any);
  await cas.connect();
  assert.ok(cas.messages.some((message) => message.t === "ready" && message.reset));
  assert.deepEqual([...cas.records.keys()].sort(), [...all.keys()].sort());
});

test("too much at once has to wait, and nothing of it is lost", async () => {
  const many = Array.from({ length: 50 }, (_, i) => ({ op: randomUUID(), type: "put", ...comment("B", `Number ${i}`) }));
  let limited: any;
  for (let i = 0; i < 8 && !limited; i++) {
    const before = ben.messages.length;
    ben.sendRaw({ t: "ops", ops: many.map((op) => ({ ...op, op: randomUUID(), id: randomUUID() })) });
    const answer = () => ben.messages.slice(before).find((message) => message.t === "ack" || message.t === "error");
    await until(() => answer() !== undefined, "an answer");
    if (answer()!.t === "error") limited = answer();
  }
  assert.equal(limited.code, "rate_limited");
  assert.ok(limited.retryAfter > 0 && limited.retryAfter <= 10);
});

test("a private conversation can't be found or settled by who was left out", async () => {
  const secret = comment("A", "Only for Ben", {}, [ben.id]);
  await ana.do(secret);
  const settle = { kind: "resolved", id: `resolved/${secret.id}`, body: { target: secret.id, isResolved: true } };
  assert.ok((await ben.do(settle)).ok);
  const codes = [];
  for (const op of [
    { ...settle, type: "delete" },
    { ...settle, body: { target: secret.id, isResolved: false } },
    { type: "delete", kind: "comment", id: secret.id },
    { type: "delete", kind: "comment", id: randomUUID() },
  ]) {
    codes.push(((await cas.do(op)) as any).code);
  }
  assert.deepEqual(codes, ["missing", "missing", "missing", "missing"]);
  assert.equal(ana.records.get(settle.id)?.body?.isResolved, true);
});
