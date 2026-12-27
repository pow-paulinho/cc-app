// Who the signed-in person is, and a project or a repository made as them (CC-75): what
// Settings' Account tab shows (CC-77) and the two writes it proposes, with the session the app handed back
// (sessions.ts) and never a machine's key, to exactly these paths of the service, to no board's
// routes and never /v1/mcp (pow/commitcycle apps/api/src/routes/identity.ts:268-272 and
// :340-366; auth.ts:441-486):
//
//   GET  /v1/me                        who the session is: their projects, each with their role
//                                      in it and its repositories
//   POST /v1/projects                  {"name"}: a new project, whose owner the person becomes
//   POST /v1/projects/<project>/repos  {"repo", "name"}: a repository added to a project, which
//                                      makes the board <project>/<repo>
//
// The read goes only when the app asks, which it does while Settings' Account tab shows, and at
// most once in 30 seconds for a service: asked again sooner, the core answers what the last read
// brought, which it keeps in memory only. A write that was sent lets the next read go at once,
// so that the window shows what the board holds now. The board counts these requests on the
// person's own ceiling, with their reads of its boards (routes.ts, BOARD_LIMIT); a project has a
// ceiling of its own, five a minute (PROJECT_LIMIT), which the board's 429 says in its words.
//
// The writes go only as a person confirmed each in the app, one at a time with every other write
// (dispatch.ts), once: never again on their own, on a connection that is not kept, following no
// redirect. The board's refusal is passed on in its words, cleared of the session. A 401 means
// the board no longer takes the session: the core forgets it, and the app signs the person out.

import { BOARD_PROTOCOL, NAME, origin, outsidePerimeter } from "../board/client.ts";
import { boardWords as refusalWords } from "../board/writes.ts";
import { couldNotReach } from "../network/unreachable.ts";
import { ACCOUNT_ROWS, ACCOUNT_TEXT, type AccountAction, ROLES, WRITE_FAILURES_MAX, WRITE_REFUSAL_MAX } from "../protocol/messages.ts";
import { cut } from "../protocol/schema.ts";
import { abortError, redact, type Runtime } from "../runtime/index.ts";
import { boardWords, type Sessions } from "./sessions.ts";

export const ACCOUNT = {
  /** The least time between two reads of GET /v1/me for one service. */
  readFloorMs: 30_000,
  /** How long one request may take, its body included, before it counts as no answer. */
  requestTimeoutMs: 10_000,
} as const;

type Rows<T> = { rows: T[]; left_out: number };
export type AccountRepo = { id: string; name: string };
export type AccountProject = { id: string; name: string; role: (typeof ROLES)[number]; repos: Rows<AccountRepo> };

export type AccountReadResult =
  | { status: "read"; email: string; projects: Rows<AccountProject>; read_at: string }
  | { status: "signed_out"; message: string }
  | { status: "refused"; http: number; message: string }
  | { status: "failed"; message: string };

export type AccountWriteResult =
  | { action: "project.create"; status: "done"; project: { id: string; name: string } }
  | { action: "project.repo"; status: "done"; repo: { project: string; id: string; name: string } }
  | { action: AccountAction; status: "refused"; http: number; message: string; failures?: { field: string; message: string }[] }
  | { action: AccountAction; status: "failed"; sent: boolean; message: string };

export type AccountWriteFields = { name: string } | { project: string; repo: string };

/** The last read of a service, for the session it was read with. */
type Kept = { token: string; startedAt: number; stale: boolean; answer?: AccountReadResult; reading?: Promise<AccountReadResult> };

/** An answer read whole, its body parsed when it is JSON, or why there is none. */
type Answer = { response: Response; body: unknown } | { message: string };

const PATH = /^\/v1\/(me|projects|projects\/[a-z0-9][a-z0-9._-]{0,62}\/repos)$/;
const EMAIL = /^[^\s@]+@[^\s@]+$/;
const FIELD = /^[a-z_]{1,40}$/;

const isObject = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);

export class Account {
  /** The last read of each service, by origin. In memory only. */
  private readonly kept = new Map<string, Kept>();

  constructor(
    private readonly runtime: Runtime,
    private readonly sessions: Sessions,
  ) {}

  /**
   * account.read: GET /v1/me with the session held for the service of `base`, or, within 30
   * seconds of the last read with that session, what it brought. Nothing is sent with no
   * session. A read already under way is waited for, not sent again.
   */
  async read(base: string, signal: AbortSignal): Promise<AccountReadResult> {
    const at = origin(base);
    const token = this.sessions.token(base);
    if (!token) {
      this.kept.delete(at);
      return { status: "signed_out", message: `This Mac is not signed in at ${host(base)}.` };
    }
    let kept = this.kept.get(at);
    if (kept && kept.token !== token) {
      this.kept.delete(at);
      kept = undefined;
    }
    if (kept?.reading) {
      try {
        return await wait(kept.reading, signal);
      } catch (error) {
        // The request that sent it ended first, and took its read with it: this one reads anew.
        if (signal.aborted) throw error;
        return this.read(base, signal);
      }
    }
    if (kept?.answer && !kept.stale && this.runtime.monotonic() - kept.startedAt < ACCOUNT.readFloorMs) return kept.answer;
    const entry: Kept = { token, startedAt: this.runtime.monotonic(), stale: false };
    this.kept.set(at, entry);
    const reading = this.readMe(base, token, signal).then(
      (answer) => {
        entry.reading = undefined;
        entry.answer = answer;
        if (answer.status === "signed_out" && this.kept.get(at) === entry) this.kept.delete(at);
        return answer;
      },
      (error: unknown) => {
        // Aborted: nobody reads it, and the next read is sent, as no answer came to keep.
        if (this.kept.get(at) === entry) this.kept.delete(at);
        throw error;
      },
    );
    entry.reading = reading;
    return wait(reading, signal);
  }

  /**
   * account.write: one write a person confirmed, sent once with the session held for the
   * service of `base`; nothing with none. Throws on fields that are not the action's, which
   * the protocol's schema refuses first.
   */
  async write(base: string, action: AccountAction, fields: AccountWriteFields, signal: AbortSignal): Promise<AccountWriteResult> {
    const name = host(base);
    let path: string;
    let body: Record<string, string>;
    if (action === "project.create" && "name" in fields) {
      path = "/v1/projects";
      body = { name: fields.name };
    } else if (action === "project.repo" && "project" in fields && NAME.test(fields.project)) {
      // The console sends the repository's name as both: the board makes its id from `repo`
      // and shows `name` (apps/dashboard/src/lib/session.ts, assignRepo).
      path = `/v1/projects/${fields.project}/repos`;
      body = { repo: fields.repo, name: fields.repo };
    } else {
      throw new Error("not a write the core sends");
    }
    const token = this.sessions.token(base);
    if (!token) return { action, status: "failed", sent: false, message: `This Mac is not signed in at ${name}, so nothing was sent.` };
    const started = this.runtime.monotonic();
    const end = (result: AccountWriteResult): AccountWriteResult => {
      const how = result.status === "refused" ? `refused (${result.http})` : result.status;
      this.runtime.log(`account: ${name} ${action}, ${how}, ${Math.round(this.runtime.monotonic() - started)} ms`);
      return result;
    };
    const mayHave =
      action === "project.create"
        ? "The board may have made the project: CC reads your projects again, and shows it if it did."
        : "The board may have added the repository: CC reads your projects again, and shows it if it did.";
    const sent = await this.send(base, path, signal, { method: "POST", token, body });
    // Sent, whatever came back: the next read goes at once, to show what the board holds now.
    this.wrote(base);
    if ("message" in sent) return end({ action, status: "failed", sent: true, message: cut(`${sent.message} ${mayHave}`, 500) });
    const { response, body: answer } = sent;
    const perimeter = outsidePerimeter(response, name);
    if (response.status >= 500 || perimeter) {
      const why = perimeter?.message ?? `${name} answered ${response.status}, and nothing was sent again.`;
      return end({ action, status: "failed", sent: true, message: cut(`${why} ${mayHave}`, 500) });
    }
    if (response.status >= 400) {
      // The board no longer takes the session: the core forgets it, as for any write a person makes.
      if (response.status === 401) this.sessions.forget(base, token);
      const said = isObject(answer) ? refusalWords(answer, token) : null;
      const failures = isObject(answer) ? fieldsOf(answer.failures, token) : [];
      return end({
        action,
        status: "refused",
        http: response.status,
        message: said ?? `${name} refused it (${response.status}).`,
        ...(failures.length > 0 ? { failures } : {}),
      });
    }
    const unreadable = () =>
      end({ action, status: "failed", sent: true, message: cut(`${name} answered ${response.status} in a shape this app cannot read. ${mayHave}`, 500) });
    if (response.status < 200 || response.status >= 300 || !isObject(answer) || answer.ok !== true) return unreadable();
    if (action === "project.create") {
      const project = isObject(answer.project) ? answer.project : null;
      if (!project || typeof project.id !== "string" || !NAME.test(project.id)) return unreadable();
      return end({ action, status: "done", project: { id: project.id, name: shown(project.name, project.id) } });
    }
    const repo = isObject(answer.repo) ? answer.repo : null;
    if (!repo || typeof repo.org_id !== "string" || !NAME.test(repo.org_id) || typeof repo.repo_id !== "string" || !NAME.test(repo.repo_id)) {
      return unreadable();
    }
    return end({ action, status: "done", repo: { project: repo.org_id, id: repo.repo_id, name: shown(repo.name, repo.repo_id) } });
  }

  /** A write went to the service of `base`: the next read goes at once, whatever the last one was. */
  wrote(base: string): void {
    const kept = this.kept.get(origin(base));
    if (kept) kept.stale = true;
  }

  /** GET /v1/me, once, and its answer cut to the protocol's rows. */
  private async readMe(base: string, token: string, signal: AbortSignal): Promise<AccountReadResult> {
    const name = host(base);
    const started = this.runtime.monotonic();
    const end = (result: AccountReadResult, how: string = result.status): AccountReadResult => {
      this.runtime.log(`account: ${name} read, ${how}, ${Math.round(this.runtime.monotonic() - started)} ms`);
      return result;
    };
    const sent = await this.send(base, "/v1/me", signal, { method: "GET", token });
    if ("message" in sent) return end({ status: "failed", message: cut(sent.message, 500) });
    const { response, body } = sent;
    const perimeter = outsidePerimeter(response, name);
    if (perimeter) return end({ status: "failed", message: perimeter.message });
    if (response.status === 401) {
      this.sessions.forget(base, token);
      const said = boardWords(body, token);
      return end(
        {
          status: "signed_out",
          message: cut(`${name} no longer takes this Mac's session: it was revoked, or it expired.${said ? ` It said: ${said}` : ""}`, 500),
        },
        "signed out",
      );
    }
    if (response.status >= 500) return end({ status: "failed", message: `${name} answered ${response.status}, and nothing was sent again.` });
    if (response.status >= 400) {
      return end(
        { status: "refused", http: response.status, message: boardWords(body, token) ?? `${name} refused it (${response.status}).` },
        `refused (${response.status})`,
      );
    }
    const read = response.status === 200 ? meFrom(body) : null;
    if (!read) return end({ status: "failed", message: `${name} answered ${response.status} in a shape this app cannot read.` });
    return end({ status: "read", ...read, read_at: new Date(this.runtime.now()).toISOString() }, `${read.projects.rows.length} projects`);
  }

  /**
   * Sends one request to one of this module's paths of the service, with the protocol header,
   * following no redirect, on a connection that is not kept, and reads its whole answer within
   * the time one request may take. Rejects only with an AbortError, when `signal` aborts.
   */
  private async send(
    base: string,
    path: string,
    signal: AbortSignal,
    init: { method: "GET" | "POST"; token: string; body?: Record<string, string> },
  ): Promise<Answer> {
    const url = `${origin(base)}${path}`;
    // Built here from fixed words and a checked name: checked once more all the same.
    if (!PATH.test(new URL(url).pathname)) throw new Error("not one of the account's routes");
    const name = host(base);
    const controller = new AbortController();
    const timer = new AbortController();
    let late = false;
    const abort = () => controller.abort();
    if (signal.aborted) throw abortError();
    signal.addEventListener("abort", abort, { once: true });
    this.runtime.sleep(ACCOUNT.requestTimeoutMs, timer.signal).then(
      () => {
        late = true;
        controller.abort();
      },
      () => {},
    );
    const unanswered = (why: string) => ({
      message: late ? `${name} did not answer within ${ACCOUNT.requestTimeoutMs / 1000} s, and nothing was sent again.` : why,
    });
    try {
      let response: Response;
      try {
        response = await this.runtime.fetch(url, {
          method: init.method,
          headers: {
            "cc-protocol": String(BOARD_PROTOCOL),
            accept: "application/json",
            authorization: `Bearer ${init.token}`,
            ...(init.body === undefined ? {} : { "content-type": "application/json" }),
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

/**
 * GET /v1/me's answer, cut to the protocol's: the person's address, and each project with their
 * role and its repositories, in the board's order. Rows it cannot read are left out and counted.
 */
export function meFrom(body: unknown): { email: string; projects: Rows<AccountProject> } | null {
  if (!isObject(body) || !isObject(body.user) || !Array.isArray(body.projects)) return null;
  const email = body.user.email;
  if (typeof email !== "string" || email.length > 254 || !EMAIL.test(email)) return null;
  const projects: AccountProject[] = [];
  let leftOut = 0;
  for (const project of body.projects) {
    if (
      !isObject(project) ||
      typeof project.id !== "string" ||
      !NAME.test(project.id) ||
      !(ROLES as readonly unknown[]).includes(project.role) ||
      projects.length >= ACCOUNT_ROWS.projects
    ) {
      leftOut += 1;
      continue;
    }
    const repos: AccountRepo[] = [];
    let reposLeftOut = 0;
    for (const repo of Array.isArray(project.repos) ? project.repos : []) {
      if (!isObject(repo) || typeof repo.repo_id !== "string" || !NAME.test(repo.repo_id) || repos.length >= ACCOUNT_ROWS.repos) {
        reposLeftOut += 1;
        continue;
      }
      repos.push({ id: repo.repo_id, name: shown(repo.name, repo.repo_id) });
    }
    projects.push({
      id: project.id,
      name: shown(project.name, project.id),
      role: project.role as AccountProject["role"],
      repos: { rows: repos, left_out: reposLeftOut },
    });
  }
  return { email, projects: { rows: projects, left_out: leftOut } };
}

/** A name the board shows, trimmed, redacted and cut; its id when it has none. */
function shown(value: unknown, id: string): string {
  const text = typeof value === "string" ? value.trim() : "";
  return text === "" ? id : cut(redact(text), ACCOUNT_TEXT.name);
}

/** The board's words field by field, as its failures give them: each redacted and cleared of the session. */
function fieldsOf(value: unknown, token: string): { field: string; message: string }[] {
  if (!Array.isArray(value)) return [];
  const found: { field: string; message: string }[] = [];
  for (const failure of value) {
    if (!isObject(failure) || typeof failure.field !== "string" || !FIELD.test(failure.field)) continue;
    if (typeof failure.message !== "string" || failure.message.trim() === "") continue;
    if (found.length >= WRITE_FAILURES_MAX) break;
    found.push({ field: failure.field, message: cut(redact(failure.message).split(token).join("[session]"), WRITE_REFUSAL_MAX) });
  }
  return found;
}

/** The answer of a read under way, or an AbortError once `signal` aborts first. */
function wait<T>(reading: Promise<T>, signal: AbortSignal): Promise<T> {
  if (signal.aborted) return Promise.reject(abortError());
  return new Promise<T>((resolve, reject) => {
    const abort = () => reject(abortError());
    signal.addEventListener("abort", abort, { once: true });
    reading.then(
      (value) => {
        signal.removeEventListener("abort", abort);
        resolve(value);
      },
      (error: unknown) => {
        signal.removeEventListener("abort", abort);
        reject(error);
      },
    );
  });
}

function host(base: string): string {
  return new URL(base).host;
}
