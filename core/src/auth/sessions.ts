// Signing a person in (CC-37): how this Mac gets a person's session from a board's service,
// holds it as the app hands it back, and gives it up.
//
// The only requests this module sends, to exactly these paths of the service, and to no
// board's routes and never /v1/mcp (pow/commitcycle apps/api/src/routes/identity.ts:132-193,
// :296-339; auth.ts:97-335):
//
//   POST   /v1/auth/request-code    {"email"}: the board mails the person a six-digit code
//   POST   /v1/auth/verify          {"email", "code", "label": "mac"}: the code back, for a session
//   POST   /v1/auth/logout          with the session: the board ends it
//   GET    /v1/auth/sessions        with the session: the person's sessions
//   DELETE /v1/auth/sessions/<id>   with the session: ends another of them
//
// None is ever sent again on its own: the first two share the board's door, ten a minute
// per address, with pairing; a code is single use; and an answer that does not come is
// reported, for the person to press again. Each goes out on a connection of its own, which
// is not kept: on a pooled connection that dies once a request is written, Bun sends it again
// by itself.
//
// The session. The board hands it over once, in verify's answer. The core hands it on in
// auth.verify's answer and keeps nothing of it: the app keeps it in its Keychain and hands it
// back in session.set, which is how the core holds a session, in memory only, one for each
// service. It goes to the board as `authorization: Bearer <session>`, on the four requests
// above that take it and on the writes of the action table that name it (board/writes.ts),
// and nowhere else. No other answer carries it, no error and no log line: the board's own
// words are cleared of it before they are passed on, and the log says only which service,
// which request and how it ended.

import { BOARD_PROTOCOL, origin, outsidePerimeter } from "../board/client.ts";
import { couldNotReach } from "../network/unreachable.ts";
import { MAX_SESSIONS, ORGANIZATION_ROWS, ROLES, SESSION_ROWS } from "../protocol/messages.ts";
import { cut } from "../protocol/schema.ts";
import { abortError, redact, type Runtime } from "../runtime/index.ts";

export const AUTH = {
  /** How long one request may take, its body included, before it counts as no answer. */
  requestTimeoutMs: 10_000,
  /** What the person's Sessions list calls this Mac's session: the board keeps it on the session (auth.ts:224-238). */
  label: "mac",
} as const;

const SESSION = /^[A-Za-z0-9_-]{20,200}$/;
const SESSION_ID = /^[0-9a-f]{6,64}$/;
const ISO_TIME = /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d+)?Z$/;
const EMAIL = /^[^\s@]+@[^\s@]+$/;
const ORG = /^[a-z0-9][a-z0-9._-]{0,62}$/;

/** The board refused the request, in its own words; or no usable answer came. */
type Trouble = { status: "refused"; http: number; message: string } | { status: "failed"; message: string };

export type CodeResult = { status: "sent"; from?: string } | Trouble;

export type Organization = { id: string; role: (typeof ROLES)[number] };
export type VerifyResult = { status: "signed_in"; token: string; email: string; organizations: Organization[] } | Trouble;

export type SessionRow = {
  id: string;
  label?: string;
  created_at: string;
  expires_at: string;
  last_seen_at?: string;
  current: boolean;
};
/** The board no longer takes the session the core held, or the core holds none: it holds none now. */
type SignedOut = { status: "signed_out"; message: string };
export type ListResult = { status: "listed"; sessions: SessionRow[] } | SignedOut | Trouble;
export type RevokeResult = { status: "revoked" } | SignedOut | Trouble;
export type SignOutResult = { status: "signed_out" } | { status: "failed"; message: string };

/** An answer read whole, its body parsed when it is JSON, or why there is none. */
type Answer = { response: Response; body: unknown } | { message: string };

export class Sessions {
  /** The session the app handed over for each service, by origin. In memory only. */
  private readonly held = new Map<string, string>();

  constructor(private readonly runtime: Runtime) {}

  /**
   * session.set: the sessions the app holds, which replace what the core held. Answers the
   * services it now holds one for, never a session. Throws on more than it holds, or a
   * service named twice: the protocol's schema refuses the first.
   */
  set(sessions: { base: string; token: string }[]): { sessions: { base: string }[] } {
    if (sessions.length > MAX_SESSIONS) throw new Error(`at most ${MAX_SESSIONS} sessions`);
    const next = new Map<string, string>();
    for (const session of sessions) {
      const at = origin(session.base);
      if (next.has(at)) throw new Error(`${new URL(at).host} is named twice`);
      next.set(at, session.token);
    }
    this.held.clear();
    for (const [at, token] of next) this.held.set(at, token);
    this.runtime.log(`sessions: ${this.held.size} held`);
    return { sessions: [...this.held.keys()].map((base) => ({ base })) };
  }

  /** The session held for the service of `base`, for the writes that carry one. */
  token(base: string): string | undefined {
    return this.held.get(origin(base));
  }

  /**
   * Forgets the session of the service of `base`, if it is still `token`: the board said it
   * no longer takes it. The app, told, deletes its own copy and hands the core the rest.
   */
  forget(base: string, token: string): void {
    const at = origin(base);
    if (this.held.get(at) === token) this.held.delete(at);
  }

  /** POST /v1/auth/request-code: the board mails the person a code. Sent once, whatever happens. */
  async requestCode(base: string, email: string, signal: AbortSignal): Promise<CodeResult> {
    const sent = await this.send(base, "request-code", signal, { method: "POST", body: { email } });
    if ("message" in sent) return this.failed(base, "request-code", sent.message);
    const { response, body } = sent;
    const trouble = this.trouble(base, response, body);
    if (trouble) return this.ended(base, "request-code", trouble);
    // The board answers 202, the same for an address it knows and one it does not.
    const answer = body as Record<string, unknown>;
    if (response.status !== 202 || answer.ok !== true) {
      return this.ended(base, "request-code", unreadable(base, response));
    }
    this.runtime.log(`sign-in: ${host(base)} sent a code`);
    // Where the mail comes from, which the person searches for when it is not in the inbox.
    // The board's dev code, on a deployment without mail, is never passed on.
    const from = answer.from;
    return typeof from === "string" && from.length <= 254 && EMAIL.test(from) ? { status: "sent", from } : { status: "sent" };
  }

  /**
   * POST /v1/auth/verify, with this Mac's label: the board consumes the code and makes a
   * session, which this answer hands on, once. The core keeps nothing of it: the app hands it
   * back in session.set. Sent once, whatever happens: a code is single use.
   */
  async verify(base: string, email: string, code: string, signal: AbortSignal): Promise<VerifyResult> {
    const sent = await this.send(base, "verify", signal, { method: "POST", body: { email, code, label: AUTH.label } });
    if ("message" in sent) return this.failed(base, "verify", sent.message);
    const { response, body } = sent;
    const trouble = this.trouble(base, response, body);
    if (trouble) return this.ended(base, "verify", trouble);
    const answer = body as Record<string, unknown>;
    const token = answer.token;
    const user = answer.user as Record<string, unknown> | null | undefined;
    const address = typeof user === "object" && user !== null ? user.email : undefined;
    if (response.status !== 200 || answer.ok !== true || typeof token !== "string" || !SESSION.test(token)) {
      return this.ended(base, "verify", unreadable(base, response));
    }
    if (typeof address !== "string" || address.length > 254 || !EMAIL.test(address)) {
      return this.ended(base, "verify", unreadable(base, response));
    }
    // The request ran out of time as the board answered: nobody reads this answer. The
    // session it made is listed in the person's Sessions, labelled mac, for them to revoke.
    if (signal.aborted) throw abortError();
    const organizations: Organization[] = [];
    for (const item of Array.isArray(answer.organizations) ? answer.organizations : []) {
      if (typeof item !== "object" || item === null) continue;
      const { id, role } = item as Record<string, unknown>;
      if (typeof id !== "string" || !ORG.test(id) || !(ROLES as readonly unknown[]).includes(role)) continue;
      if (organizations.length < ORGANIZATION_ROWS) organizations.push({ id, role: role as Organization["role"] });
    }
    this.runtime.log(`sign-in: ${host(base)} signed the person in`);
    return { status: "signed_in", token, email: address, organizations };
  }

  /** GET /v1/auth/sessions with the session held: the person's sessions, this Mac's marked current. */
  async list(base: string, signal: AbortSignal): Promise<ListResult> {
    const token = this.token(base);
    if (!token) return notHeld(base);
    const sent = await this.send(base, "sessions", signal, { method: "GET", token });
    if ("message" in sent) return this.failed(base, "sessions", sent.message);
    const { response, body } = sent;
    if (response.status === 401 && !outsidePerimeter(response, host(base))) return this.signedOut(base, "sessions", token, body);
    const trouble = this.trouble(base, response, body, token);
    if (trouble) return this.ended(base, "sessions", trouble);
    const list = (body as Record<string, unknown>).sessions;
    if (response.status !== 200 || !Array.isArray(list)) return this.ended(base, "sessions", unreadable(base, response));
    const sessions: SessionRow[] = [];
    for (const item of list) {
      if (typeof item !== "object" || item === null) continue;
      const { id, label, created_at: created, expires_at: expires, last_seen_at: seen, current } = item as Record<string, unknown>;
      if (typeof id !== "string" || !SESSION_ID.test(id) || typeof current !== "boolean") continue;
      if (typeof created !== "string" || !ISO_TIME.test(created) || typeof expires !== "string" || !ISO_TIME.test(expires)) continue;
      const row: SessionRow = { id, created_at: created, expires_at: expires, current };
      if (typeof label === "string" && label.trim() !== "") row.label = cut(redact(label.trim()), 80);
      if (typeof seen === "string" && ISO_TIME.test(seen)) row.last_seen_at = seen;
      if (sessions.length < SESSION_ROWS) sessions.push(row);
    }
    this.runtime.log(`sign-in: ${host(base)} listed ${sessions.length} sessions`);
    return { status: "listed", sessions };
  }

  /** DELETE /v1/auth/sessions/<id> with the session held: the board ends another of the person's sessions. */
  async revoke(base: string, id: string, signal: AbortSignal): Promise<RevokeResult> {
    if (!SESSION_ID.test(id)) throw new Error("not a session's id");
    const token = this.token(base);
    if (!token) return notHeld(base);
    const sent = await this.send(base, `sessions/${id}`, signal, { method: "DELETE", token });
    if ("message" in sent) return this.failed(base, "revoke", sent.message);
    const { response, body } = sent;
    if (response.status === 401 && !outsidePerimeter(response, host(base))) return this.signedOut(base, "revoke", token, body);
    const trouble = this.trouble(base, response, body, token);
    if (trouble) return this.ended(base, "revoke", trouble);
    if (response.status !== 200 || (body as Record<string, unknown>).ok !== true) {
      return this.ended(base, "revoke", unreadable(base, response));
    }
    this.runtime.log(`sign-in: ${host(base)} revoked a session`);
    return { status: "revoked" };
  }

  /**
   * POST /v1/auth/logout with the session held, which the core forgets whatever the board
   * answers: signed out on this Mac at once. `failed` says the board may not have ended it.
   */
  async signOut(base: string, signal: AbortSignal): Promise<SignOutResult> {
    const token = this.token(base);
    if (!token) return { status: "signed_out" };
    this.forget(base, token);
    const sent = await this.send(base, "logout", signal, { method: "POST", token, body: {} });
    const left = "This Mac signed out all the same; the session may stay live until it is revoked from another of your sessions, or for its 30 days.";
    if ("message" in sent) return this.failed(base, "logout", `${sent.message} ${left}`);
    const { response, body } = sent;
    const trouble = this.trouble(base, response, body, token);
    // The board answers 200 to any session, live or not (identity.ts:189-193).
    if (trouble || response.status !== 200) {
      const why = trouble?.message ?? unreadable(base, response).message;
      this.runtime.log(`sign-in: ${host(base)} logout failed`);
      return { status: "failed", message: cut(`${why} ${left}`, 500) };
    }
    this.runtime.log(`sign-in: ${host(base)} ended this Mac's session`);
    return { status: "signed_out" };
  }

  /**
   * The board's refusal or the network's trouble in an answer, if it is not an answer to take:
   * a 5xx, a sign-in or a web page in front of the board, or a 4xx in the board's words.
   */
  private trouble(base: string, response: Response, body: unknown, token?: string): Trouble | null {
    const name = host(base);
    const perimeter = outsidePerimeter(response, name);
    if (response.status >= 500) {
      // The board's own 5xx says why in its words: no mail transport, or a mail that failed (auth.ts:106-110, :186-192).
      const said = perimeter ? null : boardWords(body, token);
      const why = said ? `${name} answered ${response.status}: ${said}` : `${name} answered ${response.status}, and nothing was sent again.`;
      return { status: "failed", message: cut(why, 500) };
    }
    if (perimeter) return { status: "failed", message: perimeter.message };
    if (response.status >= 400) {
      return {
        status: "refused",
        http: response.status,
        message: boardWords(body, token) ?? `${name} refused it (${response.status}).`,
      };
    }
    if (typeof body !== "object" || body === null || Array.isArray(body)) return unreadable(base, response);
    return null;
  }

  /** A 401 to a request that carried the session: the board no longer takes it, and the core forgets it. */
  private signedOut(base: string, what: string, token: string, body: unknown): SignedOut {
    this.forget(base, token);
    this.runtime.log(`sign-in: ${host(base)} no longer takes this Mac's session (${what})`);
    const said = boardWords(body, token);
    return {
      status: "signed_out",
      message: cut(`${host(base)} no longer takes this Mac's session: it was revoked, or it expired.${said ? ` It said: ${said}` : ""}`, 500),
    };
  }

  private ended<T extends Trouble>(base: string, what: string, trouble: T): T {
    this.runtime.log(`sign-in: ${host(base)} ${what} ${trouble.status === "refused" ? `refused (${trouble.http})` : "failed"}`);
    return trouble;
  }

  private failed(base: string, what: string, message: string): { status: "failed"; message: string } {
    return this.ended(base, what, { status: "failed", message: cut(message, 500) });
  }

  /**
   * Sends one request to `/v1/auth/<path>` of the service, with the protocol header, following
   * no redirect, on a connection that is not kept, and reads its whole answer within the time
   * one request may take. Rejects only with an AbortError, when `signal` aborts.
   */
  private async send(
    base: string,
    path: string,
    signal: AbortSignal,
    init: { method: "GET" | "POST" | "DELETE"; token?: string; body?: Record<string, unknown> },
  ): Promise<Answer> {
    const url = `${origin(base)}/v1/auth/${path}`;
    // Built here from fixed words and a checked id: checked once more all the same.
    if (!/^\/v1\/auth\/(request-code|verify|logout|sessions(\/[0-9a-f]{6,64})?)$/.test(new URL(url).pathname)) {
      throw new Error("not one of the sign-in routes");
    }
    const name = host(base);
    const controller = new AbortController();
    const timer = new AbortController();
    let late = false;
    const abort = () => controller.abort();
    if (signal.aborted) throw abortError();
    signal.addEventListener("abort", abort, { once: true });
    this.runtime.sleep(AUTH.requestTimeoutMs, timer.signal).then(
      () => {
        late = true;
        controller.abort();
      },
      () => {},
    );
    const unanswered = (why: string) => ({
      message: late ? `${name} did not answer within ${AUTH.requestTimeoutMs / 1000} s, and nothing was sent again.` : why,
    });
    try {
      let response: Response;
      try {
        response = await this.runtime.fetch(url, {
          method: init.method,
          headers: {
            "cc-protocol": String(BOARD_PROTOCOL),
            accept: "application/json",
            ...(init.body === undefined ? {} : { "content-type": "application/json" }),
            ...(init.token === undefined ? {} : { authorization: `Bearer ${init.token}` }),
          },
          body: init.body === undefined ? undefined : JSON.stringify(init.body),
          redirect: "manual",
          signal: controller.signal,
          keepalive: false,
        });
      } catch (error) {
        if (signal.aborted) throw abortError();
        return unanswered(couldNotReach(name, error, ", and nothing was sent again"));
      }
      let body: unknown = null;
      try {
        const text = new TextDecoder().decode(await response.arrayBuffer());
        try {
          body = JSON.parse(text);
        } catch {
          body = null;
        }
      } catch {
        if (signal.aborted) throw abortError();
        return unanswered(`${name} stopped answering midway, and nothing was sent again.`);
      }
      return { response, body };
    } finally {
      signal.removeEventListener("abort", abort);
      timer.abort();
    }
  }
}

function host(base: string): string {
  return new URL(base).host;
}

function notHeld(base: string): SignedOut {
  return { status: "signed_out", message: `This Mac is not signed in at ${host(base)}.` };
}

function unreadable(base: string, response: Response): { status: "failed"; message: string } {
  return { status: "failed", message: `${host(base)} answered ${response.status} in a shape this app cannot read.` };
}

/**
 * The board's own words in an answer: every message of `{"failures": [{field, message}]}`
 * joined by a space, else `{"error": "…"}`. Keys and poll tokens redacted, the session the
 * request carried cleared, and cut to the 500 characters a message may have.
 */
export function boardWords(body: unknown, token?: string): string | null {
  if (typeof body !== "object" || body === null) return null;
  const { failures, error } = body as { failures?: unknown; error?: unknown };
  let said: string | null = null;
  if (Array.isArray(failures)) {
    const messages = failures
      .map((failure) => (typeof failure === "object" && failure !== null ? (failure as { message?: unknown }).message : undefined))
      .filter((message): message is string => typeof message === "string" && message !== "");
    if (messages.length > 0) said = messages.join(" ");
  }
  if (said === null && typeof error === "string" && error !== "") said = error;
  if (said === null) return null;
  return cut(clear(redact(said), token), 500);
}

/** `text` with every copy of `token` taken out: a session has no prefix the log's redaction finds. */
export function clear(text: string, token?: string): string {
  return token ? text.split(token).join("[session]") : text;
}
