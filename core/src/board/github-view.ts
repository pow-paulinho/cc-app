// The board's GitHub page and its proof queue (CC-36), cut down from the board's three
// answers as a page's facts are (page-view.ts): GET github, one page of GET github/items
// with the rows that need a person, and one page of GET proofs.
//
// What the page shows follows the console's GitHub page (pow/commitcycle
// apps/dashboard/src/views/Github.vue, lib/github-page.ts): one line on the wiring, the
// count of each status of the table, and the rows that need a person, each with its
// refusal worded as the console words it. The proof queue has no page in the console: its
// words are the board's (apps/api/src/proofs.ts, and the docs' "Proof" page).
//
// No address the board wrote reaches the app. A pull request's URL is checked against the
// repository the board names (`repo`, the board's own registration): only one that is
// exactly that repository's pull request of that number is marked `linked`, and the app
// makes the github.com address itself, from the repository, the number and a commit's sha.
// The App's install and manage URLs are dropped.

import {
  GITHUB_REPO,
  GITHUB_ROWS as ROWS,
  GITHUB_STATUSES,
  PAGE_TEXT as TEXT,
  PROOF_VERDICTS,
  PROOF_WHO,
  VIEW_TEXT,
} from "../protocol/messages.ts";
import { line, timeOf } from "./view.ts";

type Status = (typeof GITHUB_STATUSES)[number];

/**
 * The page's three GETs, in order: the wiring and the counts, the first page of the table's
 * rows that need a person (the console's first view of it), and the first page of the proof
 * queue.
 */
export const GITHUB_READS = ["github", `github/items?status=needs_you&limit=${ROWS.needs_you}`, `proofs?limit=${ROWS.proofs}`] as const;

/** A pull request a row names, and whether the app may open it on github.com. */
export type GithubPr = { number: number; verified?: boolean; linked: boolean };

export type GithubPage = {
  repo?: string;
  app: { configured: boolean; installed?: boolean; account?: string };
  last_delivery_at?: string;
  counts: Record<Status, number>;
  needs_you: {
    rows: { task_id: string; title: string; state: string; at?: string; reason: string; refusal?: string; pr?: GithubPr }[];
    more: boolean;
  };
  proofs: {
    rows: {
      task_id: string;
      title: string;
      quality_gate: string;
      who: (typeof PROOF_WHO)[number];
      criteria: number;
      prs: { rows: { number: number; linked: boolean; sha?: string; merged_at?: string }[]; left_out: number };
      last_proof?: { verdict: (typeof PROOF_VERDICTS)[number]; at?: string; by?: string; verifier?: string };
    }[];
    more: boolean;
  };
};

const isObject = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);
const listOf = (value: unknown): unknown[] => (Array.isArray(value) ? value : []);
const iso = (value: unknown) => {
  const ms = timeOf(value);
  return ms === undefined ? undefined : new Date(ms).toISOString();
};
const some = (value: unknown, max: number) => line(value, max) || undefined;
const whole = (value: unknown): number | undefined =>
  typeof value === "number" && Number.isSafeInteger(value) && value >= 0 ? value : undefined;

/** The board's repository, `owner/name`, when it is one GitHub could have. */
export function githubRepo(value: unknown): string | undefined {
  if (typeof value !== "string") return undefined;
  const repo = value.trim();
  return GITHUB_REPO.test(repo) ? repo : undefined;
}

/**
 * Whether `url` is exactly the pull request `number` of `repo` on github.com: https, no
 * user, port, query or fragment, and the path `/<owner>/<name>/pull/<number>`, the owner and
 * the name in any case, as GitHub takes them.
 */
export function isPullRequestOf(url: unknown, repo: string | undefined, number: number): boolean {
  if (typeof url !== "string" || repo === undefined) return false;
  let parsed: URL;
  try {
    parsed = new URL(url);
  } catch {
    return false;
  }
  if (parsed.protocol !== "https:" || parsed.hostname !== "github.com" || parsed.port !== "") return false;
  if (parsed.username || parsed.password || parsed.search || parsed.hash) return false;
  return parsed.pathname.toLowerCase() === `/${repo.toLowerCase()}/pull/${number}`;
}

const REFUSED = /^merged, and the closing gate refused it:\s*/i;

/**
 * A refusal as the console's GitHub page words it (lib/github-page.ts, reasonOf): the
 * gate's words without their lead, and a short label for the table.
 */
export function refusalOf(attention: string): { label: string; detail: string } {
  const detail = attention.replace(REFUSED, "").trim();
  const gate = /quality gate is "([^"]+)" and nothing has been attached/i.exec(detail);
  if (gate) return { label: `evidence missing: ${gate[1]}`, detail };
  const zone = /in "([^"]+)", which this task never declared/i.exec(detail);
  if (zone) return { label: `undeclared zone: ${zone[1]}`, detail };
  if (/have no mutation event/i.test(detail)) return { label: "edits the hook did not see", detail };
  const first = detail.split(/(?<=\.)\s/)[0] ?? detail;
  return { label: first.length > 80 ? `${first.slice(0, 79)}…` : first || "refused at close", detail };
}

/** GET github: the wiring and the counts. Null when the answer is not the board's GitHub page. */
function wiringFrom(body: unknown): Pick<GithubPage, "repo" | "app" | "last_delivery_at" | "counts"> | null {
  if (!isObject(body) || !isObject(body.app) || !isObject(body.counts)) return null;
  const app = body.app;
  const given = body.counts;
  const counts = Object.fromEntries(GITHUB_STATUSES.map((status) => [status, whole(given[status]) ?? 0])) as Record<Status, number>;
  return {
    repo: githubRepo(body.repo),
    app: {
      configured: app.configured === true,
      // null: GitHub could not say, which the page says as unknown.
      installed: typeof app.installed === "boolean" ? app.installed : undefined,
      account: some(app.account, TEXT.person),
    },
    last_delivery_at: iso(isObject(body.webhook) ? body.webhook.last_received_at : undefined),
    counts,
  };
}

/** The rows of GET github/items?status=needs_you, newest first, as the board pages them. */
function needsYouFrom(body: unknown, repo: string | undefined): GithubPage["needs_you"] | null {
  if (!isObject(body) || !Array.isArray(body.items)) return null;
  const rows: GithubPage["needs_you"]["rows"] = [];
  for (const item of body.items) {
    if (!isObject(item) || item.status !== "needs_you" || typeof item.task_id !== "string") continue;
    const attention = typeof item.reason === "string" ? item.reason : "";
    const refusal = attention ? refusalOf(attention) : null;
    const number = whole(item.pr_number);
    const pr: GithubPr | undefined =
      number !== undefined && number > 0
        ? {
            number,
            verified: typeof item.pr_verified === "boolean" ? item.pr_verified : undefined,
            linked: isPullRequestOf(item.pr_url, repo, number),
          }
        : undefined;
    rows.push({
      task_id: line(item.task_id, VIEW_TEXT.id) ?? "",
      title: line(item.title, TEXT.title) ?? "",
      state: line(item.state, TEXT.name) ?? "",
      at: iso(item.at),
      reason: line(refusal?.label ?? "", TEXT.line) || "refused at close",
      refusal: refusal ? some(refusal.detail, TEXT.line) : undefined,
      pr,
    });
    if (rows.length === ROWS.needs_you) break;
  }
  const more = (typeof body.next === "string" && body.next !== "") || body.items.length > rows.length;
  return { rows, more };
}

/** The tasks of GET proofs: merged, refused only for evidence, and waiting for someone to look. */
function proofsFrom(body: unknown, repo: string | undefined): GithubPage["proofs"] | null {
  if (!isObject(body) || !Array.isArray(body.items)) return null;
  const rows: GithubPage["proofs"]["rows"] = [];
  for (const item of body.items) {
    if (!isObject(item) || typeof item.id !== "string") continue;
    const prs = listOf(item.prs)
      .filter(isObject)
      .flatMap((pr) => {
        const number = whole(pr.number);
        if (number === undefined || number === 0) return [];
        const linked = isPullRequestOf(pr.url, repo, number);
        const sha = typeof pr.head_sha === "string" && /^[0-9a-f]{7,40}$/i.test(pr.head_sha) ? pr.head_sha.toLowerCase() : undefined;
        // A commit opens only on the repository its pull request is on.
        return [{ number, linked, sha: linked ? sha : undefined, merged_at: iso(pr.merged_at) }];
      });
    const last = isObject(item.last_proof) ? item.last_proof : null;
    const verdict = last && (PROOF_VERDICTS as readonly unknown[]).includes(last.verdict) ? (last.verdict as (typeof PROOF_VERDICTS)[number]) : null;
    rows.push({
      task_id: line(item.id, VIEW_TEXT.id) ?? "",
      title: line(item.title, TEXT.title) ?? "",
      quality_gate: line(item.quality_gate, TEXT.name) ?? "",
      // A gate that is a person's call: a verifier leaves it (proofs.ts, ProofItem.who).
      who: item.who === "verifier" ? "verifier" : "person",
      criteria: listOf(item.acceptance_criteria).filter((text) => typeof text === "string").length,
      prs: { rows: prs.slice(0, ROWS.proof_prs), left_out: Math.max(prs.length - ROWS.proof_prs, 0) },
      last_proof:
        last && verdict
          ? { verdict, at: iso(last.at), by: some(last.by, TEXT.person), verifier: some(last.verifier, TEXT.person) }
          : undefined,
    });
    if (rows.length === ROWS.proofs) break;
  }
  const more = (typeof body.next === "string" && body.next !== "") || body.items.length > rows.length;
  return { rows, more };
}

/**
 * The GitHub page from its three answers. Null when any of them is not of the board's
 * shape: the page then says the board answered in a shape this app cannot read.
 */
export function githubPageFrom(answers: { github: unknown; items: unknown; proofs: unknown }): GithubPage | null {
  const wiring = wiringFrom(answers.github);
  if (!wiring) return null;
  const needsYou = needsYouFrom(answers.items, wiring.repo);
  const proofs = proofsFrom(answers.proofs, wiring.repo);
  if (!needsYou || !proofs) return null;
  return { ...wiring, needs_you: needsYou, proofs };
}
