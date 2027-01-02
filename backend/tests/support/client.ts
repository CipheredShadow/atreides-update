import { createHash, randomUUID } from "node:crypto";
import type { OpResult, RecordView, ServerMessage } from "../../src/protocol.ts";
import { SETUP_KEY, type Server } from "./server.ts";

/** What a phone does: keeps its copy and its unsent changes, and catches up from where it was. */
export class Client {
  readonly records = new Map<string, RecordView>();
  readonly outbox: any[] = [];
  readonly results: OpResult[] = [];
  readonly messages: ServerMessage[] = [];
  readonly arrivals = new Map<string, number>();
  private socket?: WebSocket;
  cursor = 0;
  epoch = "";
  isSynced = false;
  closeCode = 0;
  bytesIn = 0;
  bytesOut = 0;

  private readonly server: Server;
  readonly name: string;
  readonly id: string;
  readonly token: string;

  constructor(server: Server, name: string, id: string, token: string) {
    this.server = server;
    this.name = name;
    this.id = id;
    this.token = token;
  }

  static async owner(server: Server, name = "Owner"): Promise<Client> {
    const body = { key: SETUP_KEY, name, device: "Phone" };
    const { body: made } = await server.request("POST", "setup", { body });
    return new Client(server, name, made.member, made.token);
  }

  async invite(name: string): Promise<Client> {
    const { body: invite } = await this.server.request("POST", "invites", { token: this.token, body: {} });
    return Client.join(this.server, invite.code, name);
  }

  static async join(server: Server, code: string, name: string): Promise<Client> {
    const { body, status } = await server.request("POST", "join", { body: { code, name, device: "Phone" } });
    if (status !== 200) throw new Error(body.code);
    return new Client(server, name, body.member, body.token);
  }

  async connect() {
    this.isSynced = false;
    this.closeCode = 0;
    const url = `${this.server.url.replace("http", "ws")}/v1/sync`;
    const socket = new WebSocket(url, { headers: { Authorization: `Bearer ${this.token}` } } as any);
    this.socket = socket;
    socket.onmessage = ({ data }) => this.receive(String(data));
    socket.onclose = ({ code }) => {
      this.closeCode = code;
      this.isSynced = false;
    };
    await new Promise<void>((resolve, reject) => {
      socket.onopen = () => resolve();
      socket.onerror = () => reject(new Error("refused"));
    });
    this.sendRaw({ t: "hello", v: 1, cursor: this.cursor, epoch: this.epoch });
    await until(() => this.isSynced || this.closeCode !== 0, "synced");
  }

  async disconnect() {
    this.socket?.close();
    await until(() => this.closeCode !== 0, "closed");
  }

  private receive(data: string) {
    this.bytesIn += data.length;
    const message = JSON.parse(data) as ServerMessage;
    this.messages.push(message);
    if (message.t === "ready") {
      if (message.reset) this.records.clear();
      this.epoch = message.epoch;
    } else if (message.t === "records") {
      for (const record of message.records) {
        this.arrivals.set(record.id, performance.now());
        if (record.deleted) this.records.delete(record.id);
        else this.records.set(record.id, record);
      }
      this.cursor = message.cursor;
    } else if (message.t === "synced") {
      this.cursor = message.cursor;
      this.isSynced = true;
      this.flush();
    } else if (message.t === "ack") {
      for (const result of message.results) {
        this.results.push(result);
        const index = this.outbox.findIndex((op) => op.op === result.op);
        if (index >= 0) this.outbox.splice(index, 1);
      }
    }
  }

  sendRaw(content: unknown) {
    const text = typeof content === "string" ? content : JSON.stringify(content);
    this.bytesOut += text.length;
    this.socket!.send(text);
  }

  private flush() {
    for (let i = 0; i < this.outbox.length; i += 50) this.sendRaw({ t: "ops", ops: this.outbox.slice(i, i + 50) });
  }

  /** Kept until the server says it has it. */
  queue(op: object): any {
    const whole = { op: randomUUID(), type: "put", ...op };
    this.outbox.push(whole);
    if (this.isSynced) this.sendRaw({ t: "ops", ops: [whole] });
    return whole;
  }

  async do(op: object): Promise<OpResult> {
    const { op: id } = this.queue(op);
    return this.result(id);
  }

  async result(id: string): Promise<OpResult> {
    await until(() => this.results.some((result) => result.op === id), "an answer");
    return this.results.findLast((result) => result.op === id)!;
  }

  share = (title: string, note: string) => ({
    kind: "share",
    id: `share/${this.id}/${keyOf(title)}`,
    body: { title: novel(title), note, sharedAt: Date.now() },
  });

  reading = (title: string, chapter: number) => ({
    kind: "reading",
    id: `reading/${this.id}/${keyOf(title)}`,
    body: { title: novel(title), status: "Reading", chapter, updatedAt: Date.now() },
  });

  reaction = (target: string, reaction = "Love") => ({
    kind: "reaction",
    id: `reaction/${this.id}/${target}`,
    body: { target, reaction },
  });
}

export const keyOf = (title: string) => createHash("sha256").update(title).digest("hex");

export const novel = (title: string) => ({ type: "Novel", title, sourceId: "1234567890123456789", url: "/novel" });

export const comment = (title: string, text: string, more: object = {}, audience?: string[]) => ({
  kind: "comment",
  id: randomUUID() as string,
  body: { title: novel(title), text, writtenAt: Date.now(), ...more },
  audience,
});

export async function until(check: () => boolean, what: string, timeout = 8000) {
  const end = performance.now() + timeout;
  while (!check()) {
    if (performance.now() > end) throw new Error(`Waited too long for ${what}`);
    await new Promise((resolve) => setTimeout(resolve, 2));
  }
}
