import CCBoardView
import Foundation

// The board's GitHub page and its proof queue (CC-36), in the console's order and words
// (pow/commitcycle apps/dashboard/src/views/Github.vue and lib/github-page.ts): one line on
// how the board is wired to GitHub, the count of each status of its table, then the rows
// that need a person, which is what the console's page opens on. The proof queue has no
// page in the console: its words are the board's (apps/api/src/proofs.ts, and the docs'
// "Proof" page). Each task opens its page in the app; each pull request and commit of the
// board's repository opens on github.com, and nothing else does.

extension PagePresenter {
    /// The console's name for each status of its GitHub table.
    public static func label(_ status: PageView.GithubStatus) -> String {
        switch status {
        case .needsYou: "Needs you"
        case .closedOnMerge: "Closed on merge"
        case .paused: "Paused"
        case .waitingPr: "Waiting on a PR"
        case .unverified: "Merge not verified"
        }
    }

    /// The console's count of a status, which the board caps at 1,000: '1000+' from there.
    static func githubCount(_ value: Int, _ context: StudioContext) -> String {
        value >= 1000 ? "\(StudioPresenter.number(1000, context))+" : StudioPresenter.number(value, context)
    }

    /// What the console's status line says of the App.
    public static func appStatus(_ app: PageView.GithubApp) -> String {
        guard app.configured else { return "App not configured on this board" }
        switch app.installed {
        case true?: return app.account.map { "App installed on \($0)" } ?? "App installed"
        case false?: return "App not installed"
        case nil: return "App status unknown"
        }
    }

    static func githubSections(_ page: PageView.GithubPage, board: BoardName, context: StudioContext) -> [PageSection] {
        [githubWiring(page, context: context), githubStatuses(page, context: context), needsYou(page, board: board, context: context),
         proofQueue(page, board: board, context: context)]
    }

    /// The console's status line, as facts: the repository, the App and the last delivery.
    static func githubWiring(_ page: PageView.GithubPage, context: StudioContext) -> PageSection {
        var facts = [PageFact(label: "Repository", value: page.repo ?? "No repository connected")]
        facts.append(PageFact(label: "GitHub App", value: appStatus(page.app)))
        let delivery = page.lastDeliveryAt.flatMap(PairingPresenter.date).map { StudioPresenter.ago($0, context: context) }
        facts.append(PageFact(label: "Last delivery", value: delivery ?? "None yet"))
        return PageSection(id: "github-wiring", title: "Connection", blocks: [.facts(facts)])
    }

    /// The count of each status, in the console's order.
    static func githubStatuses(_ page: PageView.GithubPage, context: StudioContext) -> PageSection {
        let facts = PageView.GithubStatus.allCases.map { status in
            PageFact(label: label(status), value: githubCount(page.counts[status], context))
        }
        return PageSection(id: "github-statuses", title: "On this board", blocks: [.facts(facts)])
    }

    /// The rows that need a person: merged, and the closing gate refused them.
    static func needsYou(_ page: PageView.GithubPage, board: BoardName, context: StudioContext) -> PageSection {
        let rows = page.needsYou.rows.map { needsYouRow($0, repo: page.repo, board: board, context: context) }
        var blocks: [PageBlock] = [rows.isEmpty ? .empty("Nothing here yet.") : .rows(rows)]
        let left = max(page.counts.needsYou - rows.count, 0)
        if page.needsYou.more || left > 0 {
            blocks.append(.more(left > 0 ? "\(githubCount(left, context)) more not listed here" : "More not listed here"))
        }
        return PageSection(
            id: "github-needs-you", title: label(.needsYou), count: githubCount(max(page.counts.needsYou, rows.count), context),
            blocks: blocks)
    }

    /// A task the gate refused at its merge: its refusal as the console words it, the gate's
    /// words, its pull request and when. Pressed, its page opens; its pull request opens on
    /// github.com when it is the board's repository's.
    static func needsYouRow(_ row: PageView.NeedsYouRow, repo: String?, board: BoardName, context: StudioContext) -> PageRow {
        var lines = [row.reason.uppercasedFirst]
        if let refusal = row.refusal, refusal.lowercased() != row.reason.lowercased() { lines.append(refusal.uppercasedFirst) }
        var links: [LinkRow] = []
        if let pr = row.pr {
            var line = "Pull request #\(pr.number)"
            // The console's mark for a merge GitHub has not confirmed.
            if pr.verified == false { line += " · Not confirmed by GitHub" }
            if let link = githubLink(pr.number, linked: pr.linked, repo: repo, board: board) {
                links.append(link)
            } else {
                line += " · not on the board's repository"
            }
            lines.append(line)
        }
        if let at = row.at.flatMap(PairingPresenter.date) { lines.append(StudioPresenter.ago(at, context: context)) }
        return PageRow(
            id: "needs-you-\(row.taskId)", eyebrow: row.taskId, title: row.title, lines: lines,
            chip: Chip(text: row.state, tone: tone(ofTask: row.state)),
            voiceOver: "\(row.taskId), \(row.title), \(row.state). " + lines.joined(separator: ". ") + ". Opens \(row.taskId)",
            place: .task(board, row.taskId), links: links)
    }

    /// The tasks waiting for proof: merged, refused only for want of evidence.
    static func proofQueue(_ page: PageView.GithubPage, board: BoardName, context: StudioContext) -> PageSection {
        let rows = page.proofs.rows.map { proofRow($0, repo: page.repo, board: board, context: context) }
        var blocks: [PageBlock] = [
            rows.isEmpty
                ? .empty("No task waits for proof. A task merged and refused only for want of evidence waits here until it is proved.")
                : .rows(rows)
        ]
        if page.proofs.more { blocks.append(.more("More tasks wait for proof than the \(StudioPresenter.number(rows.count, context)) listed here.")) }
        return PageSection(
            id: "github-proofs", title: "Waiting for proof", count: page.proofs.more ? nil : StudioPresenter.number(rows.count, context),
            blocks: blocks)
    }

    /// A task of the proof queue: its gate, who can prove it, its criteria, its last proof,
    /// and its merged pull requests and their commits.
    static func proofRow(_ row: PageView.ProofRow, repo: String?, board: BoardName, context: StudioContext) -> PageRow {
        let criteria = "\(StudioPresenter.number(row.criteria, context)) \(row.criteria == 1 ? "criterion" : "criteria")"
        var lines = ["Quality gate: \(row.qualityGate) · \(criteria)"]
        lines.append(row.who == .verifier ? "A verifier can prove it" : "A person's call: a verifier leaves it")
        var chip: Chip?
        if let proof = row.lastProof {
            let verdict = verdictChip(proof.verdict)
            chip = verdict
            let when = proof.at.flatMap(PairingPresenter.date).map { StudioPresenter.ago($0, context: context) }
            let by = [proof.by, proof.verifier.map { "with \($0)" }, when].compactMap { $0 }.joined(separator: " · ")
            lines.append("Last proof: \(verdict.text.lowercased())" + (by.isEmpty ? "" : " · \(by)"))
        } else {
            lines.append("No proof left yet")
        }
        var links: [LinkRow] = []
        for pr in row.prs.rows {
            var line = "Pull request #\(pr.number)"
            if let merged = pr.mergedAt.flatMap(PairingPresenter.date) { line += " · merged \(StudioPresenter.ago(merged, context: context))" }
            if let link = githubLink(pr.number, linked: pr.linked, repo: repo, board: board) {
                links.append(link)
                if let sha = pr.sha, let repo, let commit = GitHubLink(board: board, repository: repo, target: .commit(sha)) {
                    links.append(LinkRow(text: commit.label, voiceOver: commit.voiceOver, place: .githubLink(commit), hint: GitHubLink.opens))
                }
            } else {
                line += " · not on the board's repository"
            }
            lines.append(line)
        }
        if row.prs.leftOut > 0 { lines.append("\(StudioPresenter.number(row.prs.leftOut, context)) more pull requests not listed here") }
        return PageRow(
            id: "proof-\(row.taskId)", eyebrow: row.taskId, title: row.title, lines: lines, chip: chip,
            voiceOver: "\(row.taskId), \(row.title)" + (chip.map { ", last proof \($0.text.lowercased())" } ?? "") + ". "
                + lines.joined(separator: ". ") + ". Opens \(row.taskId)",
            place: .task(board, row.taskId), links: links)
    }

    /// A proof's verdict, in the tone of what it says.
    static func verdictChip(_ verdict: PageView.ProofVerdict) -> Chip {
        switch verdict {
        case .pass: Chip(text: "Pass", tone: .success, voiceOver: "Last proof: pass")
        case .fail: Chip(text: "Fail", tone: .danger, voiceOver: "Last proof: fail")
        case .unclear: Chip(text: "Unclear", tone: .warning, voiceOver: "Last proof: unclear")
        }
    }

    /// The button that opens a pull request on github.com: only one the core found to be the
    /// board's repository's, and only on a repository GitHub could have.
    static func githubLink(_ number: Int, linked: Bool, repo: String?, board: BoardName) -> LinkRow? {
        guard linked, let repo, let link = GitHubLink(board: board, repository: repo, target: .pullRequest(number)) else { return nil }
        return LinkRow(text: link.label, voiceOver: link.voiceOver, place: .githubLink(link), hint: GitHubLink.opens)
    }
}
