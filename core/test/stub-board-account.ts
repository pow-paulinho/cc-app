// The stub board's side of who a person is, and of the projects and repositories they make
// (CC-75), as pow/commitcycle@21aeb12 answers a person's session: GET /v1/me
// (apps/api/src/routes/identity.ts:268-272), POST /v1/projects and POST
// /v1/projects/<project>/repos (identity.ts:340-366, auth.ts:441-486), with the board's own
// refusals, word for word. A machine's key, or no session, gets "Sign in first." from each
// (identity.ts:250), as every identity route past the door answers it.
//
// A project is an organization: the stub starts with one for each tenant of its boards, each
// board a repository of it. A person belongs to a project as the stub's other identity routes
// say: a person signed in with a code (CC-37) by the roles of their `orgs`, a person a test
// names (CC-41) to every project the stub's boards are in, by their role, and either to every
// project they made since, as its owner.

import type { StubPerson } from "./stub-board-admin.ts";
import type { Queued, StubUser } from "./stub-board.ts";

/** A project as the board's identity store holds it (identity.ts, Organization), with its repositories (Repo). */
export type StubProject = {
  id: string;
  name: string;
  created_at: string;
  created_by: string;
  repos: { repo_id: string; name: string; created_at: string }[];
};

/** Who a session is, as the stub's other identity routes know them. */
type Member = { user_id: string; email: string; created_at: string; orgs: Record<string, "owner" | "member"> };

export type AccountContext = {
  projects: StubProject[];
  /** The person a session is, with their role in each project; null for a key, or none. */
  member: (key: string | null) => Member | null;
  /** The person behind `key` becomes a member of `project`, with `role`. */
  join: (key: string, project: string, role: "owner" | "member") => void;
  /** Whether a board already holds data under this id, with no project (CC-1309): a tenant of the stub's boards. */
  inUse: (id: string) => boolean;
  now: () => number;
  /** When each person last made a project, on the stub's clock, for the board's five a minute. */
  projectDoor: Map<string, number[]>;
};

/** PROJECT_LIMIT, apps/api/wrangler.jsonc: five a minute, per person. */
export const PROJECTS_PER_MINUTE = 5;

/** `Acme Corp` → `acme-corp`: the board's own (identity.ts:348-355). */
export function slugify(name: string): string {
  return name
    .normalize("NFD")
    .replace(/[\u0300-\u036f]/g, "")
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-+|-+$/g, "")
    .slice(0, 40);
}

/** The projects a stub starts with: one for each tenant of its boards, each board a repository of it. */
export function projectsOf(boards: string[], at: string): StubProject[] {
  const projects: StubProject[] = [];
  for (const board of boards) {
    const [tenant, repo] = board.split("/") as [string, string];
    let project = projects.find((candidate) => candidate.id === tenant);
    if (!project) {
      project = { id: tenant, name: tenant, created_at: at, created_by: "U-1", repos: [] };
      projects.push(project);
    }
    project.repos.push({ repo_id: repo, name: repo, created_at: at });
  }
  return projects;
}

/** Who a session is: a person signed in with a code, or one a test names; null for anyone else. */
export function memberOf(
  key: string | null,
  sessionEmail: (key: string) => string | null,
  users: StubUser[],
  people: StubPerson[],
  boards: string[],
  extra: Map<string, Record<string, "owner" | "member">>,
  userId: (email: string) => string,
  at: string,
): Member | null {
  if (key === null) return null;
  const email = sessionEmail(key);
  const user = email === null ? undefined : users.find((candidate) => candidate.email === email);
  if (user) return { user_id: userId(user.email), email: user.email, created_at: at, orgs: { ...user.orgs } };
  const person = people.find((candidate) => candidate.session === key);
  if (!person) return null;
  const orgs: Record<string, "owner" | "member"> = {};
  for (const board of boards) orgs[board.split("/")[0] ?? ""] = person.role;
  return { user_id: person.user_id, email: person.email, created_at: at, orgs: { ...orgs, ...(extra.get(key) ?? {}) } };
}

const failures = (status: number, field: string, message: string, headers?: Record<string, string>): Queued => ({
  status,
  body: { ok: false, failures: [{ field, message }] },
  ...(headers ? { headers } : {}),
});

/** Whether a path is one of the routes this module answers. */
export function isAccountPath(pathname: string): boolean {
  return pathname === "/v1/me" || pathname === "/v1/projects" || /^\/v1\/projects\/[^/]+\/repos$/.test(pathname);
}

/** Answers a request to one of these routes; undefined for one that is not. */
export function accountAnswer(context: AccountContext, method: string, url: URL, key: string | null, text: string | undefined): Queued | undefined {
  if (!isAccountPath(url.pathname)) return undefined;
  const member = context.member(key);
  // identity.ts:250: anything here needs a person; a machine's key is not one.
  if (!member || key === null) return { status: 401, body: { error: "Sign in first." } };
  const at = new Date(context.now()).toISOString();
  const byAge = <T extends { created_at: string }>(rows: T[]) => [...rows].sort((a, b) => (a.created_at < b.created_at ? -1 : a.created_at > b.created_at ? 1 : 0));

  // GET /v1/me: identity.ts:268-272, the projects ordered by when they were made, as their repositories are.
  if (url.pathname === "/v1/me") {
    if (method !== "GET") return { status: 404, body: { error: "not found" } };
    const projects = byAge(context.projects.filter((project) => member.orgs[project.id] !== undefined)).map((project) => ({
      id: project.id,
      name: project.name,
      created_at: project.created_at,
      created_by: project.created_by,
      role: member.orgs[project.id],
      repos: byAge(project.repos).map((repo) => ({ org_id: project.id, ...repo })),
    }));
    return { body: { user: { id: member.user_id, email: member.email, created_at: member.created_at }, projects } };
  }
  if (method !== "POST") return { status: 404, body: { error: "not found" } };
  let body: Record<string, unknown> = {};
  if ((text ?? "").trim() !== "") {
    try {
      const parsed: unknown = JSON.parse(text ?? "");
      body = typeof parsed === "object" && parsed !== null && !Array.isArray(parsed) ? (parsed as Record<string, unknown>) : {};
    } catch {
      return { status: 400, body: { error: "body must be JSON" } };
    }
  }

  // POST /v1/projects: identity.ts:340-354 and createProject, auth.ts:441-471.
  if (url.pathname === "/v1/projects") {
    const now = context.now();
    const door = (context.projectDoor.get(member.user_id) ?? []).filter((when) => now - when < 60_000);
    if (door.length >= PROJECTS_PER_MINUTE) {
      context.projectDoor.set(member.user_id, door);
      return failures(429, "rate", "That is a lot of projects at once. Wait a minute.", { "cc-rate": "limited" });
    }
    context.projectDoor.set(member.user_id, [...door, now]);
    const trimmed = String(body.name ?? "").trim();
    if (!trimmed) return failures(400, "name", "A project needs a name — it becomes the address of its board.");
    const base = slugify(trimmed);
    if (!base) return failures(400, "name", "That name has no letters or digits in it, so there is no address to make from it.");
    let id = base;
    for (let n = 2; context.projects.some((project) => project.id === id) || context.inUse(id); n++) id = `${base}-${n}`;
    const project: StubProject = { id, name: trimmed, created_at: at, created_by: member.user_id, repos: [] };
    context.projects.push(project);
    context.join(key, id, "owner");
    const { repos: _, ...org } = project;
    return { status: 201, body: { ok: true, project: org } };
  }

  // POST /v1/projects/<project>/repos: identity.ts:357-363 and assignRepo, auth.ts:473-486.
  const projectId = decodeURIComponent(url.pathname.split("/")[3] ?? "");
  const project = context.projects.find((candidate) => candidate.id === projectId);
  if (!project || member.orgs[projectId] === undefined) return failures(403, "org", "You do not belong to that project.");
  const rawRepo = String(body.repo ?? "");
  const name = String(body.name ?? "").trim() || rawRepo.trim();
  const repoId = slugify(rawRepo);
  if (!repoId) return failures(400, "repo", "A repository needs a name — it is the second half of every board address.");
  if (project.repos.some((repo) => repo.repo_id === repoId)) {
    return failures(409, "repo", `This project already has a repository called "${repoId}".`);
  }
  const repo = { repo_id: repoId, name, created_at: at };
  project.repos.push(repo);
  return { status: 201, body: { ok: true, repo: { org_id: project.id, ...repo } } };
}
