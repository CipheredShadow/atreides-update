import worker, { CircleRoom as Room } from "../../src/index.ts";

/** The real room, which also counts the rows it reads and writes. Only ever part of the tests. */
export class CircleRoom extends Room {
  private readonly cursors: SqlStorageCursor<any>[] = [];

  constructor(ctx: DurableObjectState, env: any) {
    const cursors: SqlStorageCursor<any>[] = [];
    const exec = ctx.storage.sql.exec.bind(ctx.storage.sql);
    Object.defineProperty(ctx.storage.sql, "exec", {
      value: (...args: [string]) => {
        const cursor = exec(...args);
        cursors.push(cursor);
        return cursor;
      },
    });
    super(ctx, env);
    this.cursors = cursors;
  }

  override async fetch(request: Request): Promise<Response> {
    if (!request.url.endsWith("/v1/rows")) return super.fetch(request);
    let [read, written] = [0, 0];
    for (const cursor of this.cursors) {
      read += cursor.rowsRead;
      written += cursor.rowsWritten;
    }
    return Response.json({ read, written });
  }
}

export default worker;
