import { CircleRoom } from "./CircleRoom.ts";

export { CircleRoom };

export interface Env {
  CIRCLE: DurableObjectNamespace<CircleRoom>;
  SETUP_KEY?: string;
}

export default {
  /** Turns away what can't be meant for the Circle before it counts as a request to it. */
  async fetch(request, env): Promise<Response> {
    const { pathname } = new URL(request.url);
    if (!pathname.startsWith("/v1/")) return new Response(null, { status: 404 });
    if (Number(request.headers.get("Content-Length") ?? 0) > 4096) return new Response(null, { status: 413 });
    return env.CIRCLE.getByName("circle").fetch(request);
  },
} satisfies ExportedHandler<Env>;
