import assert from "node:assert/strict";
import { after, before, test } from "node:test";
import { Client, comment, until } from "./support/client.ts";
import { Server, SETUP_KEY } from "./support/server.ts";

let server: Server;
let owner: Client;
before(async () => {
  server = await Server.start();
});
after(() => server.dispose());

const setUp = (key: string) => server.request("POST", "setup", { body: { key, name: "Owner", device: "Phone" } });
const invite = (body = {}) => server.request("POST", "invites", { token: owner.token, body });
const join = (code: string, name = "Friend") =>
  server.request("POST", "join", { body: { code, name, device: "Phone" } });

test("only the right key makes the owner, and only once", async () => {
  assert.equal((await setUp("wrong")).body.code, "code_invalid");
  owner = await Client.owner(server);
  assert.ok(owner.token);
  assert.deepEqual(await setUp(SETUP_KEY), { status: 409, body: { code: "already_set_up" } });
});

test("nothing opens without a valid session", async () => {
  assert.equal((await server.request("GET", "devices")).status, 401);
  assert.equal((await server.request("GET", "devices", { token: "x".repeat(43) })).status, 401);
  const stranger = new Client(server, "Stranger", owner.id, "x".repeat(43));
  await assert.rejects(stranger.connect(), /refused/);
});

let friend: Client;
test("an invitation works once, and not after it was withdrawn or ran out", async () => {
  const { body: used } = await invite();
  friend = await Client.join(server, used.code.toLowerCase(), "Friend");
  assert.equal((await join(used.code)).body.code, "code_invalid");

  const { body: withdrawn } = await invite();
  await server.request("DELETE", `invites/${withdrawn.id}`, { token: owner.token });
  assert.equal((await join(withdrawn.code)).body.code, "code_invalid");

  const { body: old } = await invite();
  await server.whileStopped((database) => database.exec("UPDATE invites SET expires_at = 1"));
  assert.equal((await join(old.code)).body.code, "code_invalid");
});

test("only the owner invites, removes and sees everyone's devices", async () => {
  const token = friend.token;
  assert.equal((await server.request("POST", "invites", { token, body: {} })).status, 403);
  assert.equal((await server.request("DELETE", `members/${owner.id}`, { token })).status, 403);
  const theirs = (await server.request("GET", "devices", { token })).body;
  assert.deepEqual(theirs.devices.map((device: any) => device.member), [friend.id]);
  const all = (await server.request("GET", "devices", { token: owner.token })).body.devices;
  assert.equal(all.length, 2);
  const ownersDevice = all.find((device: any) => device.member === owner.id);
  assert.equal((await server.request("DELETE", `devices/${ownersDevice.id}`, { token })).status, 404);
});

test("a sixth member is turned away, also with an invitation from before", async () => {
  const codes = await Promise.all([1, 2, 3, 4].map(async () => (await invite()).body.code));
  for (const code of codes.slice(0, 3)) assert.equal((await join(code)).status, 200);
  assert.deepEqual((await join(codes[3]!)).body, { code: "circle_full" });
  assert.equal((await invite()).body.code, "circle_full");
});

test("a new phone joins as the same member, and a lost one is signed out", async () => {
  await friend.connect();
  const { body: replacement } = await invite({ member: friend.id });
  const renewed = await Client.join(server, replacement.code, "Ignored");
  assert.equal(renewed.id, friend.id);

  const { devices } = (await server.request("GET", "devices", { token: renewed.token })).body;
  const lost = devices.find((device: any) => !device.isThis);
  assert.equal((await server.request("DELETE", `devices/${lost.id}`, { token: owner.token })).status, 204);
  await until(() => friend.closeCode === 4001, "the lost phone to be signed out");
  await assert.rejects(friend.connect(), /refused/);
  friend = renewed;
  await friend.connect();
});

test("a removed member loses access at once, and what they shared stays", async () => {
  await owner.connect();
  const words = comment("A", "Still here");
  await friend.do(words);
  assert.equal((await server.request("DELETE", `members/${friend.id}`, { token: owner.token })).status, 204);
  await until(() => friend.closeCode === 4001, "the member to be signed out");
  assert.equal((await server.request("GET", "devices", { token: friend.token })).status, 401);
  await until(() => owner.records.get(friend.id)?.body?.isActive === false, "the others to hear of it");
  assert.equal(owner.records.get(words.id)?.body?.text, "Still here");
  assert.equal(owner.records.get(friend.id)?.body?.name, "Friend");
});

test("a removed member comes back as themselves with a new invitation", async () => {
  const { body } = await invite({ member: friend.id });
  const back = await Client.join(server, body.code, "Friend");
  assert.equal(back.id, friend.id);
  await until(() => owner.records.get(friend.id)?.body?.isActive === true, "the member to be back");
  assert.equal((await server.request("POST", "leave", { token: back.token })).status, 204);
  assert.equal((await server.request("GET", "devices", { token: back.token })).status, 401);
  assert.equal((await server.request("POST", "leave", { token: owner.token })).status, 403);
});

test("an owner who lost every phone gets back in with another key", async () => {
  server.setupKey = "another-long-key-only-for-tests";
  await server.restart();
  const { body } = await setUp(server.setupKey);
  assert.equal(body.member, owner.id);
  assert.equal((await server.request("GET", "devices", { token: owner.token })).status, 401);
  assert.equal((await server.request("GET", "devices", { token: body.token })).status, 200);
});

test("guessing invitations is stopped", async () => {
  const codes = [];
  for (let i = 0; i < 11; i++) codes.push((await join("GUESS")).body.code);
  assert.equal(codes.at(0), "code_invalid");
  assert.equal(codes.at(-1), "rate_limited");
});
