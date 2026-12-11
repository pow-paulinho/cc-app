// A stand-in for the board, on this machine's loopback, for the core's tests.
//
// It answers the routes the core reads the way the real board does (JSON with the
// cc-protocol header, 401 for a key it does not know, 404 "No such board."), records
// every request it gets, and lets a test queue the answer to the next request on a
// path: any status, any body, HTML, a redirect, a missing header or a delay.

export type Recorded = { method: string; path: string; authorized: boolean; protocol: string | null };

export type Queued = {
  status?: number;
  body?: unknown;
  /** Raw text instead of JSON, such as an HTML page. */
  text?: string;
  headers?: Record<string, string>;
  /** Leave out the cc-protocol header. */
  noProtocolHeader?: boolean;
  delayMs?: number;
};

export type StubBoard = {
  base: string;
  requests: Recorded[];
  /** Answers the next request whose path starts with `path` with `answer`. */
  next(path: string, answer: Queued): void;
  stop(): void;
};

export function startStubBoard(boards: Record<string, string> = { "pow/cc-app": "ccm_stub0123456789abcdef" }): StubBoard {
  const requests: Recorded[] = [];
  const queue: { path: string; answer: Queued }[] = [];

  const reply = async (answer: Queued): Promise<Response> => {
    if (answer.delayMs) await Bun.sleep(answer.delayMs);
    const headers: Record<string, string> = { ...(answer.headers ?? {}) };
    if (!answer.noProtocolHeader) headers["cc-protocol"] = "1";
    if (answer.text !== undefined) {
      headers["content-type"] ??= "text/html";
      return new Response(answer.text, { status: answer.status ?? 200, headers });
    }
    headers["content-type"] ??= "application/json; charset=utf-8";
    return new Response(answer.body === undefined ? null : JSON.stringify(answer.body), {
      status: answer.status ?? 200,
      headers,
    });
  };

  const server = Bun.serve({
    hostname: "127.0.0.1",
    port: 0,
    async fetch(request) {
      const url = new URL(request.url);
      const authorization = request.headers.get("authorization") ?? "";
      const key = authorization.startsWith("Bearer ") ? authorization.slice(7) : null;
      requests.push({
        method: request.method,
        path: url.pathname + url.search,
        authorized: key !== null,
        protocol: request.headers.get("cc-protocol"),
      });
      const queued = queue.findIndex((entry) => (url.pathname + url.search).startsWith(entry.path));
      if (queued !== -1) {
        const [entry] = queue.splice(queued, 1);
        return reply(entry!.answer);
      }
      if (url.pathname === "/health") {
        return reply({
          body: {
            ok: true,
            protocol: 1,
            min_protocol: 1,
            latest: "0.1.26",
            started_at: "2026-12-11T18:22:23.198Z",
            ref: "main",
            commit: "21aeb122c7224b3545788a2e8585c7ab7e598898",
          },
        });
      }
      const match = /^\/v1\/([^/]+)\/([^/]+)\/(.+)$/.exec(url.pathname);
      if (!match) return reply({ text: "<!doctype html><title>CC</title>", noProtocolHeader: true });
      const board = `${match[1]}/${match[2]}`;
      if (key === null || !Object.values(boards).includes(key)) {
        return reply({ status: 401, body: { error: "Sign in first — this board is not public." } });
      }
      if (boards[board] !== key) return reply({ status: 404, body: { error: "No such board." } });
      if (match[3] === "mode") return reply({ body: { mode: "memory", chosen: false } });
      return reply({ status: 404, body: { error: "Not found." } });
    },
  });

  return {
    base: `http://127.0.0.1:${server.port}`,
    requests,
    next: (path, answer) => queue.push({ path, answer }),
    stop: () => server.stop(true),
  };
}
