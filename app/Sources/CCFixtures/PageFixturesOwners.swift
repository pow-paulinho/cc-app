import CCBoardView
import Foundation

// The zones' owners and the board's settings (CC-34), as the core would read them of
// pow/commitcycle: the same facts as core/protocol/fixtures/page.view/owners.result.json and
// settings.result.json, and their long and empty states.
extension PageFixtures {
    // MARK: - Whether the owners are members

    /// The board could say who is a member: three seats.
    static let zoneOwners = PageView.ZoneOwners(determined: true, seats: 3)

    /// The board could not say, in its own words.
    static let longZoneOwners = PageView.ZoneOwners(
        determined: false,
        reason: "This board knows no members for this organization, so whether an owner is one of them cannot be established. An organization always has at least one member, so this is a board that cannot answer rather than an empty one."
    )

    // MARK: - The owners

    /// The owner of the schema with a request waiting, a designer who is not a member,
    /// cycle init's placeholder, and a zone nobody owns.
    static func owners() -> PageView.Rows<PageView.Owner> {
        .init(rows: [
            .init(
                owner: "owner@example.com", resolution: .member, highRisk: 2,
                zones: .init(rows: [
                    .init(id: "contracts", name: "Shared contracts", risk: .high, defaultPolicy: .readOnly),
                    .init(id: "schema", name: "Database schema", risk: .high, defaultPolicy: .deny, declared: 5, waiting: 1),
                ]),
                waiting: .init(rows: [
                    .init(
                        id: "REQ-88", taskId: "CC-1431", taskTitle: "Show a zone's risk in the task drawer", zoneId: "schema",
                        zoneName: "Database schema", mode: .write, createdAt: iso(-30 * 60))
                ])),
            .init(
                owner: "design@example.com", resolution: .stranger, highRisk: 0,
                zones: .init(rows: [.init(id: "brand", name: "Brand and design system", risk: .low, defaultPolicy: .open, declared: 1, waiting: 1)]),
                waiting: .init(rows: [
                    .init(
                        id: "REQ-80", taskId: "CC-1419", taskTitle: "Keep the board's filters in the address", zoneId: "brand",
                        zoneName: "Brand and design system", mode: .read, createdAt: iso(-60 * 60))
                ])),
            .init(
                owner: "TODO@example.com", resolution: .unowned, highRisk: 0,
                zones: .init(rows: [.init(id: "enforcement", name: "Enforcement layers", risk: .medium, defaultPolicy: .readOnly, declared: 1)])),
            .init(owner: "", resolution: .unowned, highRisk: 0, zones: .init(rows: [.init(id: "docs", name: "Docs", risk: .low, defaultPolicy: .open)])),
        ])
    }

    /// Sixty owners with long addresses, the first carrying every zone and every request
    /// the page lists, and more left out of each.
    static func longOwners() -> PageView.Rows<PageView.Owner> {
        PageView.Rows(rows: (0..<60).map(longOwner), leftOut: 4)
    }

    static func longOwner(_ index: Int) -> PageView.Owner {
        let name = "Brand, design system and every asset the website and the console share"
        let zones: [PageView.OwnedZone] =
            index == 0
            ? (0..<60).map { PageView.OwnedZone(id: "zone-with-a-long-id-\($0)", name: "\(name) \($0)", risk: .high, defaultPolicy: .deny, declared: 40, waiting: 12) }
            : []
        let waiting: [PageView.WaitingRequest] =
            index == 0
            ? (0..<60).map {
                PageView.WaitingRequest(
                    id: "REQ-\(1_200 + $0)", taskId: "CC-\(14_000 + $0)",
                    taskTitle: "Explain, beside each zone of the map, which paths it holds, who owns it, and what a person asks for to write",
                    zoneId: "zone-with-a-long-id-\($0)", zoneName: "\(name) \($0)", mode: .write, createdAt: iso(Double(-$0 * 700)))
            }
            : []
        return PageView.Owner(
            owner: "an-owner-with-a-long-address-\(index)@a-long-domain-name.example.com", resolution: .unknown, highRisk: index == 0 ? 60 : 1,
            zones: PageView.Rows(rows: zones, leftOut: index == 0 ? 5 : 2), waiting: PageView.Rows(rows: waiting, leftOut: index == 0 ? 680 : 3))
    }

    // MARK: - The settings

    /// pow/commitcycle's settings: governance, chosen; open when the core is down; agent pull
    /// requests off; two places a verifier looks; and the gates its 42 tasks carry.
    static func settings() -> PageView.Settings {
        PageView.Settings(
            mode: .read(.init(mode: .governance, chosen: true)),
            failurePolicy: .read(.init(policy: .open)),
            prPolicy: .read(.init(prOpen: false, githubRepo: "pow/commitcycle", credential: "CC_GITHUB_TOKEN", never: .init(rows: never))),
            proof: .read(
                .init(
                    urlLabels: .init(rows: ["Preview", "Staging"]), notes: "Open the preview of the branch, then the logs.",
                    ciRequired: .init(rows: ["build", "test"]))),
            gates: .read(
                .init(
                    tasks: 42,
                    counts: .init(rows: [.init(gate: "none", tasks: 30), .init(gate: "visual review", tasks: 9), .init(gate: "regression suite", tasks: 3)])))
        )
    }

    /// Settings whose texts run long, and a part the board refused: the failure policy,
    /// with the board's sentence.
    static func longSettings() -> PageView.Settings {
        PageView.Settings(
            mode: .read(.init(mode: .memory, chosen: false)),
            failurePolicy: .unread(
                message: "pow/commitcycle refused the request (403): the failure policy is readable by the board's own members only."),
            prPolicy: .read(
                .init(
                    prOpen: true, githubRepo: "an-organization-with-a-long-name/a-repository-with-an-even-longer-name-than-that",
                    credential: "CC_GITHUB_TOKEN_FOR_THE_SELF_HOSTED_DEPLOYMENT", never: .init(rows: never))),
            proof: .read(
                .init(
                    urlLabels: .init(rows: ["Preview of the branch", "Staging", "The logs", "The design review board", "Production canary"]),
                    notes: String(
                        repeating: "Open the preview of the branch first, then the logs of its last deploy, and compare both with the criteria. ", count: 8),
                    ciRequired: .init(rows: (1...10).map { "build-and-test-on-a-long-matrix-entry-\($0)" }))),
            gates: .read(
                .init(
                    tasks: 12_480,
                    counts: .init(rows: [
                        .init(gate: "none", tasks: 9_000), .init(gate: "visual review", tasks: 2_400), .init(gate: "API contract check", tasks: 600),
                        .init(gate: "regression suite", tasks: 400), .init(gate: "QA sign-off", tasks: 80),
                    ])))
        )
    }

    /// A board nobody configured: every setting at the board's default, and no tasks yet.
    static func emptySettings() -> PageView.Settings {
        PageView.Settings(
            mode: .read(.init(mode: .memory, chosen: false)),
            failurePolicy: .read(.init(policy: .open)),
            prPolicy: .read(.init(prOpen: false, credential: "CC_GITHUB_TOKEN", never: .init(rows: never))),
            proof: .read(.init(urlLabels: .init(rows: []), ciRequired: .init(rows: []))),
            gates: .read(.init(tasks: 0, counts: .init(rows: [])))
        )
    }

    /// What the board says never turns on, whatever the PR policy (routes/board-config.ts).
    static let never = ["pr.merge", "pr.automerge", "trunk-push"]
}
