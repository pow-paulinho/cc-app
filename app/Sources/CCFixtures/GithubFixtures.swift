import CCBoardView
import Foundation

// The GitHub page's fixture data (CC-36): what merged, what needs a person and the proof
// queue, as the core gives them for pow/commitcycle.

extension PageFixtures {
    /// Two tasks the gate refused at their merge, one of them on a pull request GitHub has
    /// not confirmed, and two waiting for proof: one a verifier can prove, one a person's call.
    public static func github() -> PageView.GithubPage {
        PageView.GithubPage(
            repo: "pow/commitcycle", app: .init(configured: true, installed: true, account: "pow"), lastDeliveryAt: iso(-3 * 60),
            counts: .init(needsYou: 2, closedOnMerge: 41, paused: 1, waitingPr: 3, unverified: 1),
            needsYou: .init(rows: [
                .init(
                    taskId: "CC-212", title: "Billing export to CSV", state: "In Review", at: iso(-50 * 60), reason: "evidence missing: tests",
                    refusal: "The quality gate is \"tests\" and nothing has been attached as evidence.",
                    pr: .init(number: 318, verified: true, linked: true)),
                .init(
                    taskId: "CC-207", title: "Rate limits for the intake", state: "In Review", at: iso(-5 * 3600), reason: "undeclared zone",
                    refusal: "It edits apps/api/src/db/schema/limits.ts in \"schema\", which this task never declared.",
                    pr: .init(number: 311, verified: false, linked: true)),
            ]),
            proofs: .init(rows: [
                .init(
                    taskId: "CC-198", title: "The machines table lists every key", qualityGate: "tests", who: .verifier, criteria: 3,
                    prs: .init(rows: [
                        .init(number: 296, linked: true, sha: "9f2c4e1a7b3d5f60812c4e6a8b0d2f4a6c8e0b1d", mergedAt: iso(-26 * 3600))
                    ]),
                    lastProof: .init(verdict: .fail, at: iso(-20 * 3600), by: "agent", verifier: "pnpm test")),
                .init(
                    taskId: "CC-201", title: "The console's empty states", qualityGate: "review", who: .person, criteria: 2,
                    prs: .init(rows: [.init(number: 302, linked: true, sha: "3c5e7a9b1d2f4a6c8e0b1d3f5a7c9e1b2d4f6a8c", mergedAt: iso(-8 * 3600))])),
            ]))
    }

    /// Every list at the core's caps: 50 rows that need a person and more, 20 tasks waiting
    /// for proof and more, each title and refusal long, a pull request of another repository,
    /// and counts past what the board counts.
    static func longGithub() -> PageView.GithubPage {
        var page = github()
        page.counts = .init(needsYou: 1000, closedOnMerge: 1000, paused: 12, waitingPr: 88, unverified: 7)
        let refusal = String(
            repeating: "It edits app/Sources/CCForMacUI/Studio/StudioView.swift in \"app\", which this task never declared, and the hook did not see it. ",
            count: 3)
        page.needsYou = .init(rows: (0..<50).map { longNeedsYou($0, refusal: refusal) }, more: true)
        page.proofs = .init(rows: (0..<20).map(longProof), more: true)
        return page
    }

    static func longNeedsYou(_ index: Int, refusal: String) -> PageView.NeedsYouRow {
        let at: TimeInterval = -Double(index + 1) * 3600
        let reason = index % 3 == 0 ? "edits the hook did not see" : "undeclared zone"
        let verified: Bool? = index % 2 == 0 ? false : nil
        let pr = PageView.GithubPr(number: 2000 - index, verified: verified, linked: index != 1)
        let title = "A title long enough to wrap at the smallest window, as a person writes one when the task is a large one \(index)"
        return PageView.NeedsYouRow(
            taskId: "CC-\(900 - index)", title: title, state: "In Review", at: iso(at), reason: reason, refusal: refusal, pr: pr)
    }

    static func longProof(_ index: Int) -> PageView.ProofRow {
        let merged: TimeInterval = -Double(index + 2) * 86_400
        let prs: [PageView.MergedPr] = (0..<5).map { pr in
            let sha: String? = pr != 4 ? String(repeating: "\(pr)a", count: 20) : nil
            return PageView.MergedPr(number: 1500 - index * 5 - pr, linked: pr != 4, sha: sha, mergedAt: iso(merged))
        }
        let proved: TimeInterval = -Double(index + 1) * 3600
        let last: PageView.LastProof? =
            index % 3 == 0 ? PageView.LastProof(verdict: .unclear, at: iso(proved), by: "owner@example.com", verifier: "bun test") : nil
        let title = "A task merged and refused only for want of evidence, with a long title \(index)"
        return PageView.ProofRow(
            taskId: "CC-\(700 - index)", title: title, qualityGate: "tests", who: index % 2 == 0 ? .verifier : .person, criteria: 12,
            prs: PageView.Rows(rows: prs, leftOut: 2), lastProof: last)
    }

    /// A board wired to no repository, whose App is not configured: nothing to show.
    static func emptyGithub() -> PageView.GithubPage {
        PageView.GithubPage(
            repo: nil, app: .init(configured: false), lastDeliveryAt: nil, counts: .init(), needsYou: .init(rows: []), proofs: .init(rows: []))
    }
}
