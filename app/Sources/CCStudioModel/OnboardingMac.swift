import Foundation

// The onboarding's tools and repositories, steps 3 and 4 (CC-68): claude, codex (CC-65) and
// cycle, and each paired board's checkout on this Mac, as each board's Agent sessions page shows
// them (CC-57), each with its Choose…, which the app answers with the page's own open panel over
// the onboarding. The rows are the page's, in its words: the tools add what each program is for
// and what cannot be done without it, and the repositories name each row's board. The onboarding
// keeps none of it: what is chosen is checked and kept as the page keeps it (``MacSetupStore``),
// and neither step is needed to continue.

extension OnboardingModel {
    /// Step 3's rows: claude, codex (CC-65), then cycle, as the sessions page shows them, with
    /// what each is for and what cannot be done without it under its name. A program a later
    /// build adds to ``MacProgram`` shows as the page shows it.
    public var tools: [PageRow] {
        OnboardingRows.tools(mac, copy: copy)
    }

    /// Step 4's rows: each paired board's checkout on this Mac, as its sessions page shows it,
    /// under the board's name, in the order the boards are paired. None while no board is.
    public var repositories: [PageRow] {
        OnboardingRows.repositories(boards, mac: mac)
    }

    /// What the rows' buttons do: Choose…, which comes to the model's own Choose…, and nothing
    /// else of the Studio's actions, whose rows these are.
    public var rowActions: StudioActions {
        StudioActions(
            open: { _ in }, readAgain: { _ in }, showPairing: {}, setAppearance: { _ in },
            choose: { [weak self] choice in self?.choose(choice) })
    }
}

/// The onboarding's rows of this Mac, made from the sessions page's own (CC-68).
enum OnboardingRows {
    /// Each program's row: its name, what it is for and what cannot be done without it, then
    /// where it is, found, chosen or looked for in vain, and why the last file chosen was
    /// refused, with its path and Choose…, as the sessions page says them. The page's own line
    /// on what claude's absence costs gives way to the onboarding's, which says more.
    static func tools(_ mac: MacSetup, copy: OnboardingCopy) -> [PageRow] {
        MacProgram.allCases.map { program in
            let shared = SessionsPresenter.programRow(program, mac: mac, saysWithout: false)
            let said = (OnboardingText.tools[program] ?? []).map { copy[$0] }
            var row = PageRow(
                id: shared.id, title: shared.title, lines: said + shared.lines, code: shared.code, chip: shared.chip,
                voiceOver: said.isEmpty ? shared.voiceOver : "\(shared.voiceOver). \(said.joined(separator: " "))")
            row.actions = shared.actions
            return row
        }
    }

    /// Each board's checkout row, as its sessions page shows it, titled with the board's name:
    /// the folder the core accepted, the one it is checking, why it refused the last one chosen,
    /// or that none is chosen yet; and Choose….
    static func repositories(_ boards: [BoardName], mac: MacSetup) -> [PageRow] {
        boards.map { board in
            let shared = SessionsPresenter.checkoutRow(board, mac: mac, title: board.description)
            var row = PageRow(
                id: board.description, title: shared.title, lines: shared.lines, code: shared.code, chip: shared.chip,
                voiceOver: shared.voiceOver)
            row.actions = shared.actions
            return row
        }
    }
}
