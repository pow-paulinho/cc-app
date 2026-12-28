// The stub board as a program of its own, for the app's tests, which run where bun is
// not installed: CI compiles it next to the core (`bun run build:stub`).
//
// It serves one board, pow/cc-app, on this machine's loopback, with a few of every
// fact the reader reads, and what the app's pages read of CC-4 and P-1, the record CC-1's
// close wrote, CC-4's file and the audit trail its events make (CC-33), and what the board saw
// of CC-4's hand-in (CC-51), and writes one line to stdout: where it listens, the board, and
// the key it accepts. Then it reads commands from stdin, one JSON object a line, and
// answers each with one line:
//
//   {"patch_title": {"task": "CC-2", "title": "…"}}  → {"ok": true}; the task's
//                                                        updated_at moves to now
//   {"move": {"task": "CC-5", "state": "In Review"}}   → {"ok": true}; the task moves, and the
//                                                        board writes its transition event
//   {"requests": true}                                 → {"requests": [{"method", "path"}, …]}
//   {"add_request": {"id": "REQ-2", "task": "CC-3", "zone": "core", "mode"?: "write"}}
//                                                      → {"ok": true}; a pending access request
//                                                        created now, and the board's
//                                                        access_requested event (CC-7)
//   {"set_grant": {"task": "CC-2", "expires": "…", "zones"?: [{"id", "mode", "expires"?}]}}
//                                                      → {"ok": true}; the task's grant, and the
//                                                        board's gate_passed event (CC-7)
//   {"board_event": {"task", "type", "reason", "state"?, "request"?: {"id", "state"}, "ago_ms"?}}
//                                                      → {"ok": true}; one of the board's own
//                                                        events, as escalation.ts and gate.ts
//                                                        word it, dated ago_ms before now
//                                                        (CC-32). The task moves to `state`
//                                                        first, its grant gone once it leaves
//                                                        In Progress; the request named is
//                                                        decided, approved or denied.
//
// And the board's state as the menu shows it (CC-6), for every request to the board's routes:
//
//   {"hold": true|false}    → {"ok": true}; while true, no answer comes until it is false again
//   {"down": true|false}    → {"ok": true}; while true, every answer is a 503: cannot be reached
//   {"revoke": true}        → {"ok": true}; the key stops working: every answer is a 401
//
// And the one write the core sends (CC-29), POST access-requests/<id>/resolve, which
// decides REQ-1 and any request added, in the name of owner@example.com, who paired KEY:
//
//   {"members": 2}          → {"ok": true}; the board counts this many members: more than one
//                              is a team board, which refuses a paired machine's decision
//                              with its own 403 sentence; 1 again decides
//   {"writes": true}        → {"writes": [{"method", "path", "body"}, …]}: every request to the
//                              board's routes that was not a GET, with the body it carried
//
// And CC-38's writes, as stub-board.ts answers them: POST tasks, POST plans/<id>/items/<key>/tasks,
// PUT tasks/<id>, POST tasks/<id>/transition, POST interview (no model configured: its 501)
// and POST access-requests, which `{"writes": true}` lists with the rest.
// And the writes of plans (CC-39, stub-plans.ts): with the paired machine's key, a draft from
// Markdown, which is P-2 first; a change of a draft or its preview; a proposal; a task linked
// or taken out. P-1 is active, so its change from the key is refused with the board's 403, as
// every person's step is; with the session of a person signed in (CC-37, below), who belongs to
// the board's organization, the stub takes each of a person's steps.
//
// And signing a person in (CC-37), which do what the person's mail and their other sessions do.
// owner@example.com is an owner of pow to begin with; the board takes a session of a member of
// pow on pow/cc-app, and decides REQ-1 in its person's name:
//
//   {"code": {"email"}}                    → {"code": "123456" | null}: the newest code mailed to
//                                            the address and not yet used, as the person reads it
//   {"expire_code": {"email"}}             → {"ok": true}; the 10 minutes of its codes end now
//   {"end_sessions": {"email"}}            → {"ok": true}; every session of the person ends, as a
//                                            revoke from another of their sessions does
//   {"user": {"email", "orgs"}}            → {"ok": true}; a person and their role in each
//                                            organization, {"pow": "member"}, replacing any before
//   {"zone_owner": {"zone", "owner"}}      → {"ok": true}; the zone's owner in the zone map
//   {"sessions": true}                     → {"sessions": [{"email", "label"}, …]}: every live
//                                            session, never its token
//
// And the moves of a task the core sends (CC-40), POST tasks/<id>/transition and POST
// tasks/<id>/grant/renew, as the gate answers them (stub-board-moves.ts): CC-5 in Todo has
// no spec, so the gate refuses to start it in its own words; CC-2 is In Progress, with a grant.
// A reviewer's two, PUT tasks/<id>/criteria/<n> and POST tasks/<id>/close, answer only a
// person's session: CC-4 is In Review, with two criteria and a pull request still open.
//
// And pairing's, which do what the person and the network do (stub-board.ts):
//
//   {"pairings": true}                     → {"pairings": [{"code", "label", "board", "collected"}, …]},
//                                            board null until approved
//   {"approve": {"code", "board"}}         → {"ok": true}, or {"error": "<the board's message>"}
//   {"expire": {"code"}}                   → {"ok": true}; the code's 10 minutes end now
//   {"drop_collect": {"code"}}             → {"ok": true}; the answer that hands its key over is lost
//   {"live": {"key"}}                      → {"live": true|false}: whether the key opens a board
//   {"next": {"path", "method"?, "status", "body"?}} → {"ok": true}; answers the next such request
//
// And what CC-36 reads: the GitHub page and the proof queue of pow/cc-app, its export, and
// an invite ticket as the console mints one:
//
//   {"invite": {"board"}}                  → {"ticket": "pair_…"}: a pairing approved into
//                                            that board, which GET /v1/pair/<ticket> collects
//   {"export": {"text"}}                   → {"ok": true}; GET export answers this Markdown
//
// And what ⌘K's search of the boards finds (CC-73): GET related?q=window answers CC-4, by its
// title and a file it touched, with the board's search by meaning on; any other words, none.
//
// And what CC-42 reads: CC-4 has one mention no acknowledgement discharged, from CC-2, and an
// older one CC-4 acknowledged, which GET tasks/CC-4/mentions leaves out; the organization is on
// the Team plan, which GET entitlement shows a person's session and refuses the key with the
// board's 403:
//
//   {"plan": "solo"|"team"|"lapsed"}       → {"ok": true}; the organization's plan from now on
//
// And who a person is, and the projects and repositories they make (CC-75, stub-board-account.ts):
// GET /v1/me, POST /v1/projects and POST /v1/projects/<project>/repos answer a person's session.
// pow is a project to begin with, with cc-app its one repository:
//
//   {"projects": true}                     → {"projects": [{"id", "name", "repos": ["cc-app", …]}, …]}
//
// And the guided setup (CC-82): a person whose session opens the members and machines routes, as
// a test of stub-board-admin.ts names one, and a connector's first call, which the person's AI
// client makes:
//
//   {"person": {"session", "email", "role"}} → {"ok": true}; the person, owner or member of the
//                                            stub's organizations, signed in with that session
//   {"seen": {"machine"}}                  → {"ok": true}; the board saw the machine of that id,
//                                            as its machines list gives it, call now
//
// It exits when its stdin closes.

import { machineId } from "./stub-board-admin.ts";
import {
  type StubGrant,
  startStubBoard,
  stubEvent,
  stubGithubItem,
  stubGrant,
  stubMention,
  stubMentionAck,
  stubNote,
  stubPacket,
  stubPlan,
  stubPr,
  stubQueuedProof,
  stubRequest,
  stubTask,
  stubZone,
} from "./stub-board.ts";

const BOARD = "pow/cc-app";
const KEY = "ccm_stubboard0123456789abcdef";

let held: Array<() => void> | null = null;
let down = false;
let revoked = false;
const stub = startStubBoard(
  { [BOARD]: KEY },
  {
    before: async () => {
      if (held) await new Promise<void>((resolve) => held?.push(resolve));
      // routes/identity.ts:97, as for a key the board revoked.
      if (revoked) return { status: 401, body: { error: "That session is not valid any more. Sign in again." } };
      if (down) return { status: 503, text: "<!doctype html><title>503 Service Unavailable</title>", noProtocolHeader: true };
      return undefined;
    },
  },
);
const facts = stub.facts(BOARD);
const now = Date.now();
const at = (offset: number) => new Date(now + offset).toISOString();
facts.tasks.push(
  stubTask(BOARD, { id: "CC-1", title: "The zones", state: "Done", created_at: at(-9e6), updated_at: at(-9e6) }),
  stubTask(BOARD, { id: "CC-2", title: "The core", state: "In Progress", created_at: at(-8e6), updated_at: at(-2e6) }),
  stubTask(BOARD, { id: "CC-3", title: "The reader", state: "In Progress", created_at: at(-7e6), updated_at: at(-1e6) }),
  stubTask(BOARD, {
    id: "CC-4",
    title: "The window",
    state: "In Review",
    goal: "A window that shows the board.",
    acceptance_criteria: ["It shows the board.", "It reads nothing it does not show."],
    affected_zones: [{ id: "core", mode: "read" }],
    topics: ["swiftui"],
    priority: "medium",
    plan_id: "P-1",
    plan_item: "window",
    created_at: at(-6e6),
    updated_at: at(-5e5),
  }),
  stubTask(BOARD, { id: "CC-5", title: "The menu", state: "Todo", priority: "high", created_at: at(-5e6), updated_at: at(-5e6) }),
);
facts.grants.set("CC-2", stubGrant(BOARD, { task_id: "CC-2", expires: at(8 * 3_600_000), zones: [{ id: "core", mode: "write" }] }));
facts.requests.push(stubRequest({ id: "REQ-1", task_id: "CC-3", zone_id: "core", reason: "It reads the board." }));
facts.zones.push(stubZone({ zone_id: "core", name: "The core", paths: ["core/**"] }));
facts.plans.push(stubPlan({ id: "P-1", title: "CC for Mac", current_phase: "The reader" }));
// What the pages of CC-4 and P-1 read.
facts.notes.push(
  stubNote({
    task_id: "CC-4",
    body: "## Done\n- The window.\n\n## Verification\n- swift test",
    summary: { done: ["The window."], extra: [], different: [], verification: ["swift test"] },
    criteria: { 0: "The Studio shows it." },
    at: at(-5e5),
    author: "agent",
  }),
);
facts.checks.push({ task_id: "CC-4", idx: 1, checked_by: "owner@example.com", checked_at: at(-4e5), text_hash: null });
facts.files.push({ task_id: "CC-4", path: "app/Sources/Studio.swift", status: "added", source: "diff", recorded_at: at(-5e5) });
facts.prs.push(stubPr({ task_id: "CC-4", number: 4, title: "CC-4: The window", state: "OPEN" }));
// CC-51: where CC-4 left main, its .md record still In Progress as the last move left it, and
// what the board saw of its hand-in. CC-2's page has neither, as a board older than them reads.
facts.metas.push({
  task_id: "CC-4",
  base_sha: "4f2a9c1e8b7d6a5f4e3d2c1b0a9f8e7d6c5b4a39",
  record_state: "In Progress",
  record_owner: null,
  record_seen_at: null,
});
facts.packets.set(
  "CC-4",
  stubPacket({
    ask: {
      goal: "A window that shows the board.",
      criteria: [
        { n: 1, text: "It shows the board.", claim: "The Studio shows it." },
        { n: 2, text: "It reads nothing it does not show.", claim: null },
      ],
      orphan_claims: [{ n: 3, claim: "It opens from the menu bar." }],
      zones: [{ id: "core", mode: "read" }],
    },
    files: {
      recorded_at: at(-5e5),
      rows: [
        { path: "app/Sources/Studio.swift", status: "A", zone: null, declared: null, events: [{ t: at(-5.5e5), tool: "Write" }], on_board: true },
        { path: "core/src/reader.ts", status: "M", zone: "core", declared: "read", events: [], on_board: false },
      ],
    },
    labels: {
      criteria: [
        { n: 1, label: "asserted", by: null },
        { n: 2, label: "verified", by: "owner@example.com" },
      ],
      files: [{ path: "app/Sources/Studio.swift", label: "observed" }],
    },
    counts: { unwitnessed: 1, unwatched: 0 },
    plan: { id: "P-1", title: "CC for Mac", rev: 2, item: { ref: "P-1#2", text: "The window", state: "in_review", why: "CC-4 is In Review" } },
    decisions: ["D-69"],
  }),
);
facts.audits.push({
  task_id: "CC-1",
  closed_at: at(-9e6),
  closed_by: "owner@example.com",
  body: "---\ntask: CC-1\ntitle: \"The zones\"\n---\n\n# CC-1 — audit record\n\n## What was asked\n\nThe zones, as the board keeps them.",
});
facts.events.push(stubEvent({ task_id: "CC-4", t: at(-5e5), type: "transition", reason: "In Progress → In Review — handed in", actor: "agent" }));
// CC-42: CC-4's mentions, older than its hand-in, so its history still starts with it; and the plan.
facts.events.push(
  stubMention({ from: "CC-3", to: "CC-4", fact: "the access request for core is still pending", t: at(-8e5) }),
  stubMentionAck({ task: "CC-4", mention: at(-8e5), t: at(-7e5) }),
  stubMention({ from: "CC-2", to: "CC-4", fact: "the reader's schedule changed under you", zone: "core", t: at(-6e5) }),
);
facts.plan = "team";
facts.planViews.set("P-1", {
  id: "P-1",
  title: "CC for Mac",
  state: "active",
  goal: "All of CC in the menu bar.",
  current_phase: "two",
  counts: facts.plans[0]!.counts,
  phases: [
    {
      key: "one",
      heading: "Phase 1 · The reader",
      complete: true,
      items: [{ key: "reader", text: "The reader", state: "proved", tasks: [{ task_id: "CC-3", title: "The reader", state: "In Progress", current: true }] }],
    },
    {
      key: "two",
      heading: "Phase 2 · The window",
      complete: false,
      items: [{ key: "window", text: "The window", state: "in_review", tasks: [{ task_id: "CC-4", title: "The window", state: "In Review", current: true }] }],
      // What the rest of a plan's page shows (CC-30).
      exit: [{ text: "The owner opened it", hash: "h", checked_by: "owner@example.com", checked_at: at(-4e5) }],
      not_yet: ["Deciding from the app"],
    },
  ],
  unplanned: [],
  holds: [],
  proposals: [],
});
facts.planRevisions.set("P-1", [
  { rev: 1, author: "owner@example.com", at: at(-9e5), note: null, impact: [] },
  { rev: 2, author: "owner@example.com", at: at(-6e5), note: "The window is its own item.", impact: [{ task_id: "CC-4", why: "changed", default: "rebind", chosen: "rebind", move_to: null }] },
]);

// The GitHub page and the proof queue (CC-36): the board wired to its repository, one task
// whose merge the closing gate refused, and one waiting for proof.
facts.github = {
  repo: "pow/cc-app",
  app: {
    configured: true,
    slug: "commitcycle",
    install_url: "https://github.com/apps/commitcycle/installations/new",
    installed: true,
    installation_id: 4242,
    account: "pow",
    manage_url: "https://github.com/settings/installations/4242",
  },
  webhook: { last_received_at: at(-9e4) },
  counts: { needs_you: 1, closed_on_merge: 3, paused: 0, waiting_pr: 0, unverified: 0 },
};
facts.githubItems.push(
  stubGithubItem({
    task_id: "CC-4",
    title: "The window",
    state: "In Review",
    at: at(-6e4),
    reason: 'merged, and the closing gate refused it: the quality gate is "tests" and nothing has been attached as evidence.',
    pr_number: 4,
    pr_url: "https://github.com/pow/cc-app/pull/4",
    pr_verified: true,
  }),
);
facts.proofQueue.push(
  stubQueuedProof({
    id: "CC-1",
    title: "The zones",
    acceptance_criteria: ["The zones are agreed."],
    quality_gate: "manual",
    who: "person",
    prs: [{ number: 1, url: "https://github.com/pow/cc-app/pull/1", head_sha: "0123456789abcdef0123456789abcdef01234567", merged_at: at(-8e6) }],
  }),
);
facts.exportText = "# pow/cc-app\n\n## CC-1 · The zones\n\nDone\n";
// ⌘K's search of the boards (CC-73): the words "window", sent with no task.
facts.related.set("window", [
  { task_id: "CC-4", title: "The window", state: "In Review", score: 0.92, shared: ["app/Sources/Studio.swift"], why: null, via: ["words", "files"] },
]);

const write = (value: unknown) => process.stdout.write(`${JSON.stringify(value)}\n`);
write({ base: stub.base, board: BOARD, key: KEY });

const answer = (line: string) => {
  let command: Record<string, unknown>;
  try {
    command = JSON.parse(line) as Record<string, unknown>;
  } catch {
    write({ error: "not JSON" });
    return;
  }
  const patch = command.patch_title as { task?: unknown; title?: unknown } | undefined;
  if (patch && typeof patch.task === "string" && typeof patch.title === "string") {
    const task = facts.tasks.find((candidate) => candidate.id === patch.task);
    if (!task) {
      write({ error: `no task ${patch.task}` });
      return;
    }
    task.title = patch.title;
    task.updated_at = new Date().toISOString();
    write({ ok: true });
    return;
  }
  // CC-87: a task the board holds with no list of zones at all, as one never scoped holds.
  const unset = command.unset_zones as { task?: unknown } | undefined;
  if (unset && typeof unset.task === "string") {
    const task = facts.tasks.find((candidate) => candidate.id === unset.task);
    if (!task) {
      write({ error: `no task ${unset.task}` });
      return;
    }
    (task as unknown as Record<string, unknown>).affected_zones = null;
    write({ ok: true });
    return;
  }
  const move = command.move as { task?: unknown; state?: unknown } | undefined;
  if (move && typeof move.task === "string" && typeof move.state === "string") {
    const task = facts.tasks.find((candidate) => candidate.id === move.task);
    if (!task) {
      write({ error: `no task ${move.task}` });
      return;
    }
    const from = task.state;
    const t = new Date().toISOString();
    task.state = move.state;
    task.updated_at = t;
    // gate.ts:885: the board writes the move with its own clock.
    facts.events.push(stubEvent({ task_id: task.id, t, type: "transition", reason: `${from} → ${move.state}`, actor: "owner@example.com" }));
    write({ ok: true });
    return;
  }
  const added = command.add_request as { id?: unknown; task?: unknown; zone?: unknown; mode?: unknown } | undefined;
  if (added && typeof added.id === "string" && typeof added.task === "string" && typeof added.zone === "string") {
    const t = new Date().toISOString();
    const mode = added.mode === "read" ? "read" : "write";
    facts.requests.push(stubRequest({ id: added.id, task_id: added.task, zone_id: added.zone, mode, reason: "It needs the zone.", created_at: t }));
    // escalation.ts: the board writes the request with its own clock.
    facts.events.push(stubEvent({ task_id: added.task, t, type: "access_requested", reason: `${mode} ${added.zone}`, actor: "agent" }));
    write({ ok: true });
    return;
  }
  const happened = command.board_event as
    | { task?: unknown; type?: unknown; reason?: unknown; state?: unknown; request?: { id?: unknown; state?: unknown }; ago_ms?: unknown }
    | undefined;
  if (happened && typeof happened.task === "string" && typeof happened.type === "string" && typeof happened.reason === "string") {
    const now = Date.now();
    const task = facts.tasks.find((candidate) => candidate.id === happened.task);
    if (typeof happened.state === "string") {
      if (!task) {
        write({ error: `no task ${happened.task}` });
        return;
      }
      task.state = happened.state;
      task.updated_at = new Date(now).toISOString();
      if (happened.state !== "In Progress") facts.grants.delete(task.id);
    }
    const decided = happened.request;
    if (decided && typeof decided.id === "string" && (decided.state === "approved" || decided.state === "denied")) {
      const request = facts.requests.find((candidate) => candidate.id === decided.id);
      if (!request) {
        write({ error: `no request ${decided.id}` });
        return;
      }
      request.state = decided.state;
      request.decided_by = "owner@example.com";
      request.decided_at = new Date(now).toISOString();
    }
    const ago = typeof happened.ago_ms === "number" ? happened.ago_ms : 0;
    facts.events.push(
      stubEvent({ task_id: happened.task, t: new Date(now - ago).toISOString(), type: happened.type, reason: happened.reason, actor: "owner@example.com" }),
    );
    write({ ok: true });
    return;
  }
  const granted = command.set_grant as { task?: unknown; expires?: unknown; zones?: unknown } | undefined;
  if (granted && typeof granted.task === "string" && typeof granted.expires === "string") {
    const zones = Array.isArray(granted.zones) ? (granted.zones as StubGrant["zones"]) : [];
    facts.grants.set(granted.task, stubGrant(BOARD, { task_id: granted.task, expires: granted.expires, zones }));
    // The gate writes gate_passed as it issues a grant: the reader reads the grant again.
    facts.events.push(stubEvent({ task_id: granted.task, t: new Date().toISOString(), type: "gate_passed", actor: "owner@example.com" }));
    write({ ok: true });
    return;
  }
  for (const field of ["hold", "down", "revoke"] as const) {
    if (typeof command[field] !== "boolean") continue;
    const on = command[field] as boolean;
    if (field === "hold") {
      if (on) held ??= [];
      else {
        const waiting = held ?? [];
        held = null;
        for (const go of waiting) go();
      }
    }
    if (field === "down") down = on;
    if (field === "revoke") revoked = on;
    write({ ok: true });
    return;
  }
  if (typeof command.members === "number" && Number.isInteger(command.members) && command.members >= 1) {
    facts.members = command.members;
    write({ ok: true });
    return;
  }
  if (command.writes === true) {
    write({
      writes: stub.requests.filter((r) => r.method !== "GET").map(({ method, path, body }) => ({ method, path, body: body ?? null })),
    });
    return;
  }
  if (command.requests === true) {
    write({ requests: stub.requests.map(({ method, path }) => ({ method, path })) });
    return;
  }
  if (command.pairings === true) {
    write({
      pairings: stub.pairings.map((p) => ({
        code: p.code,
        label: p.label,
        board: p.approved ? `${p.approved.tenant}/${p.approved.repo}` : null,
        collected: p.collected,
      })),
    });
    return;
  }
  // CC-82: a person whose session the members and machines routes take.
  const signedIn = command.person as Record<string, unknown> | undefined;
  if (
    signedIn &&
    typeof signedIn.session === "string" &&
    typeof signedIn.email === "string" &&
    (signedIn.role === "owner" || signedIn.role === "member")
  ) {
    const email = signedIn.email;
    stub.people.push({ session: signedIn.session, user_id: `u-${email.split("@")[0]}`, email, role: signedIn.role });
    write({ ok: true });
    return;
  }
  // CC-82: a connector's first call, by the id the machines list gives it.
  const seen = command.seen as Record<string, unknown> | undefined;
  if (seen && typeof seen.machine === "string") {
    const machine = stub.machines.find((m) => !m.revoked && machineId(m.key) === seen.machine);
    if (!machine) {
      write({ error: "no such machine" });
      return;
    }
    machine.last_seen_at = new Date().toISOString();
    write({ ok: true });
    return;
  }
  // CC-75: every project, and its repositories, as the board holds them.
  if (command.projects === true) {
    write({ projects: stub.projects.map((p) => ({ id: p.id, name: p.name, repos: p.repos.map((repo) => repo.repo_id) })) });
    return;
  }
  const named = (field: string) => command[field] as Record<string, unknown> | undefined;
  // Signing a person in (CC-37).
  if (command.sessions === true) {
    write({ sessions: stub.sessions.map(({ email, label }) => ({ email, label })) });
    return;
  }
  const mail = named("code");
  if (mail && typeof mail.email === "string") {
    write({ code: stub.code(mail.email) });
    return;
  }
  for (const [field, act] of [
    ["expire_code", stub.expireCode],
    ["end_sessions", stub.endSessions],
  ] as const) {
    const target = named(field);
    if (target && typeof target.email === "string") {
      act(target.email);
      write({ ok: true });
      return;
    }
  }
  const person = named("user");
  if (person && typeof person.email === "string" && typeof person.orgs === "object" && person.orgs !== null) {
    const orgs: Record<string, "owner" | "member"> = {};
    for (const [org, role] of Object.entries(person.orgs)) if (role === "owner" || role === "member") orgs[org] = role;
    const known = stub.users.find((user) => user.email === person.email);
    if (known) known.orgs = orgs;
    else stub.users.push({ email: person.email as string, orgs });
    write({ ok: true });
    return;
  }
  const owned = named("zone_owner");
  if (owned && typeof owned.zone === "string" && typeof owned.owner === "string") {
    const zone = facts.zones.find((z) => z.zone_id === owned.zone);
    if (!zone) {
      write({ error: "no such zone" });
      return;
    }
    zone.owner = owned.owner;
    write({ ok: true });
    return;
  }
  const approve = named("approve");
  if (approve && typeof approve.code === "string" && typeof approve.board === "string") {
    const refused = stub.approve(approve.code, approve.board);
    write(refused === null ? { ok: true } : { error: refused });
    return;
  }
  for (const [field, act] of [
    ["expire", stub.expire],
    ["drop_collect", stub.dropCollect],
  ] as const) {
    const target = named(field);
    if (target && typeof target.code === "string") {
      try {
        act(target.code);
        write({ ok: true });
      } catch (error) {
        write({ error: error instanceof Error ? error.message : "failed" });
      }
      return;
    }
  }
  const invite = named("invite");
  if (invite && typeof invite.board === "string") {
    write({ ticket: stub.invite(invite.board) });
    return;
  }
  const exported = named("export");
  if (exported && typeof exported.text === "string") {
    facts.exportText = exported.text;
    write({ ok: true });
    return;
  }
  const live = named("live");
  if (live && typeof live.key === "string") {
    write({ live: stub.opens(live.key) !== null });
    return;
  }
  // CC-42: the organization's plan.
  if (command.plan === "solo" || command.plan === "team" || command.plan === "lapsed") {
    facts.plan = command.plan;
    write({ ok: true });
    return;
  }
  const next = named("next");
  if (next && typeof next.path === "string" && typeof next.status === "number") {
    const method = typeof next.method === "string" ? next.method : undefined;
    stub.next(next.path, { status: next.status, body: next.body ?? { error: `answered ${next.status}` } }, undefined, method);
    write({ ok: true });
    return;
  }
  write({ error: "no such command" });
};

let partial = "";
const decoder = new TextDecoder();
process.stdin.on("data", (chunk: Uint8Array) => {
  const lines = (partial + decoder.decode(chunk, { stream: true })).split("\n");
  partial = lines.pop() ?? "";
  for (const line of lines) if (line.trim() !== "") answer(line);
});
const close = () => {
  stub.stop();
  process.stdout.end(() => process.exit(0));
};
process.stdin.on("end", close);
process.stdin.on("close", close);
