# The server of the Circle

A Cloudflare Worker with one Durable Object, which keeps what the members share and passes changes on as they happen.

- `src/index.ts` takes requests, `src/CircleRoom.ts` is the room, `src/records.ts` decides who sees and changes what.
- `npm ci`, then `npm run typecheck` and `npm test`. The tests run on `workerd`, the program Cloudflare runs it on.
- To run it here, copy `.dev.vars.example` to `.dev.vars` and use `npm run dev`.

See `docs/circle` for how to put it online, what it costs and how it talks to the app.
