import { build } from "esbuild";
import { Miniflare, convertV4MiniflareOptions } from "miniflare";
import { mkdtempSync, readdirSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { DatabaseSync } from "node:sqlite";

export const SETUP_KEY = "a-long-key-only-for-tests";

const bundle = build({
  entryPoints: [join(import.meta.dirname, "counted.ts")],
  bundle: true,
  format: "esm",
  target: "es2024",
  external: ["cloudflare:workers"],
  write: false,
}).then((result) => result.outputFiles[0]!.text);

/** The Circle on workerd, the program Cloudflare runs it on, with its data in a folder that outlives it. */
export class Server {
  private readonly folder = mkdtempSync(join(tmpdir(), "circle-"));
  private miniflare?: Miniflare;
  url = "";
  setupKey = SETUP_KEY;

  static async start(): Promise<Server> {
    const server = new Server();
    await server.start();
    return server;
  }

  async start() {
    const options = convertV4MiniflareOptions({
      modules: true,
      script: await bundle,
      compatibilityDate: "2026-12-01",
      durableObjects: { CIRCLE: { className: "CircleRoom", useSQLite: true } },
      resourcePersistencePath: this.folder,
      bindings: { SETUP_KEY: this.setupKey },
      port: 0,
    });
    this.miniflare = new Miniflare(options);
    this.url = (await this.miniflare.ready).origin;
  }

  /** Ends the process. */
  async stop() {
    await this.miniflare?.dispose();
    this.miniflare = undefined;
  }

  async restart() {
    await this.stop();
    await this.start();
  }

  /** Changes what is stored while the server is off, such as to let time pass. */
  async whileStopped(change: (database: DatabaseSync) => void) {
    await this.stop();
    const file = readdirSync(this.folder, { recursive: true, encoding: "utf8" }).find(
      (name) => name.endsWith(".sqlite") && !name.includes("metadata"),
    );
    const database = new DatabaseSync(join(this.folder, file!));
    change(database);
    database.close();
    await this.start();
  }

  async dispose() {
    await this.stop();
    rmSync(this.folder, { recursive: true, force: true, maxRetries: 5 });
  }

  async request(method: string, path: string, options: { token?: string; body?: unknown } = {}) {
    const headers: Record<string, string> = { "Content-Type": "application/json" };
    if (options.token) headers.Authorization = `Bearer ${options.token}`;
    const body = options.body === undefined ? undefined : JSON.stringify(options.body);
    const response = await fetch(`${this.url}/v1/${path}`, { method, headers, body });
    const text = await response.text();
    return { status: response.status, body: text ? JSON.parse(text) : null };
  }

  async rows(): Promise<{ read: number; written: number }> {
    return (await this.request("GET", "rows")).body;
  }
}
