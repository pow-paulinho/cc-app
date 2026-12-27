import AppKit
import CCBoardView
import CCDesign
import CCStudioModel
import CCTokens
import SwiftUI

/// A page of the Studio, in the room's place on the panel: a task, the board's access
/// requests, its zones, its plans or a plan. The top bar holds Back and the page's last
/// read (a console button too, where a page has one: none since CC-40); under it the page's
/// eyebrow, its title, its chips, a task's Copy prompt and Copy branch (CC-35), its line about
/// its state, and its parts, a task's moves among them (CC-40).
///
/// With keyboard navigation on, focus lands on the title as the page opens, and again as
/// another page takes its place: the title is the page's first heading, which VoiceOver
/// reads with its eyebrow, and the first stop Tab reaches in the page after the top bar's.
/// With it off, as Tab then reaches no button, the title takes no focus and draws no
/// outline. Every part's title is a heading too. Each row that opens a page, each fact that
/// does, and each console button is a control Tab reaches in reading order, with the design
/// system's focus outline. ⌘[ and Escape go back, as Back does (``CCStudioWindow``). Each
/// page opens at its top, Back's too.
struct StudioPage: View {
    let page: PageScreen
    let actions: StudioActions
    let back: @MainActor () -> Void
    /// The window's focus: the page's title is one value of it, the page's default focus.
    @FocusState.Binding var focus: StudioFocus?
    /// Raised as a board of the sidebar takes focus: the page goes back to its top.
    var toTop = 0
    /// Narrows the Board page to the filters its bar sets (CC-31): the model's.
    var filter: @MainActor (BoardList.Filters) -> Void = { _ in }
    /// Turns a list to one of its pages, as its Previous and Next do (CC-72): the model's.
    var turn: @MainActor (ListTurn) -> Void = { _ in }
    /// Where the title lies, to give it focus where SwiftUI does not (``StudioFocusAnchor``).
    @State private var titleAnchor = StudioFocusAnchor("the title")
    /// The copy button pressed last on this page, which says 'Copied' until the page changes
    /// or another is pressed (CC-35).
    @State private var copied: String?
    /// The page's focus scope, whose default focus is the title: SwiftUI is asked to give
    /// focus to it again where setting `focus` does not move it.
    @Namespace private var scope
    @Environment(\.resetFocus) private var resetFocus

    private var titleFocused: Bool { focus == .title(page.place) }

    /// The page's content, which the page scrolls back to the top of.
    private static let top = "top"

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Rectangle().fill(CCColor.border).frame(height: 1)
            ScrollViewReader { scroller in
                content
                    // The title takes focus as the page's first stop: the page shows its head.
                    .onChange(of: focus) { focus in
                        if focus == .title(page.place) { showTop(scroller) }
                    }
                    .onChange(of: toTop) { _ in showTop(scroller) }
            }
        }
        .focusScope(scope)
        .onChange(of: page.place) { _ in copied = nil }
        .task(id: page.place) {
            // The control that had focus, the row pressed or Back, leaves the window as the
            // page opens, and AppKit gives focus out again as it goes, maybe after this.
            guard NSApplication.shared.isFullKeyboardAccessEnabled else { return }
            await titleAnchor.settleFocus(
                on: .title(page.place), get: { focus }, set: { focus = $0 }, reset: { resetFocus(in: scope) })
        }
    }

    /// Scrolls the page to its top, now and once the scroll that brings the control with
    /// focus into sight, which may come after this, is done.
    private func showTop(_ scroller: ScrollViewProxy) {
        scroller.scrollTo(Self.top, anchor: .top)
        Task { @MainActor in scroller.scrollTo(Self.top, anchor: .top) }
    }

    /// The page under its top bar, in a scroll view: each page is a view of its own
    /// (``CCStudioContent``), so that each opens at its top.
    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: CCSpace.space6) {
                header
                if let notice = page.notice {
                    StudioNotice(notice: notice, actions: actions)
                }
                // The plans' steps (CC-39): the page's own here, each row's under it.
                if let plan = page.plan {
                    StudioPlanSteps(controls: plan, actions: actions)
                }
                if let loading = page.loading {
                    HStack(spacing: CCSpace.space2) {
                        if loading.isBusy {
                            ProgressView().controlSize(.small)
                        }
                        Text(loading.text).ccTextStyle(.body, color: CCColor.textSecondary)
                    }
                    .accessibilityElement(children: .combine)
                }
                if let empty = page.empty {
                    StudioPageEmpty(empty: empty, icon: empty.isNotFound ? .search01 : .inbox)
                }
                // The Board page's filters and stat chips, over its columns (CC-31).
                if let bar = page.board {
                    StudioBoardBar(bar: bar, filter: filter)
                }
                ForEach(page.sections) { section in
                    StudioPageSection(section: section, actions: actions, turn: turn)
                }
                // CC-60: a session's terminal's slot, which holds the terminal itself (CC-61).
                if let terminal = page.terminal {
                    StudioTerminalSlot(slot: terminal)
                }
            }
            .padding(CCSpace.space6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.studioPlanControls, page.plan)
            .id(Self.top)
        }
        // Tab takes focus to rows below the fold: the page scrolls to show where it went.
        .ccScrollsToFocus()
    }

    /// Back, the page's last read, and the console's button when the page has one.
    private var topBar: some View {
        HStack(spacing: CCSpace.space3) {
            Button {
                back()
            } label: {
                HStack(spacing: CCSpace.space2) {
                    CCIconView(.arrowLeft01).frame(width: CCStudioPage.iconSize, height: CCStudioPage.iconSize)
                    Text(page.back.text)
                }
            }
            .buttonStyle(.cc(.ghost))
            .fixedSize()
            .help(page.back.voiceOver)
            .accessibilityLabel(page.back.voiceOver)
            if let lastRead = page.lastRead {
                Text(lastRead)
                    .ccTextStyle(.small, color: CCColor.textSecondary)
                    .lineLimit(1)
                    .fixedSize()
            }
            Spacer(minLength: CCSpace.space4)
        }
        .padding(.horizontal, CCSpace.space6)
        .frame(height: CCStudioPage.topBarHeight)
    }

    /// The eyebrow, the title, which takes focus as the page opens under keyboard
    /// navigation, and the chips.
    private var header: some View {
        VStack(alignment: .leading, spacing: CCSpace.space2) {
            Text(page.eyebrow)
                .ccTextStyle(.small, color: CCColor.textSecondary)
                .accessibilityHidden(true)
            Text(page.title)
                .ccTextStyle(.h3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: CCStudioPage.measure, alignment: .leading)
                .background(StudioFocusAnchorView(anchor: titleAnchor))
                .focusable(NSApplication.shared.isFullKeyboardAccessEnabled)
                .focused($focus, equals: .title(page.place))
                .prefersDefaultFocus(true, in: scope)
                .ccFocusRing(cornerRadius: CCRadius.radiusSm, isFocused: titleFocused)
                .accessibilityLabel(page.voiceOver)
                .accessibilityAddTraits(.isHeader)
            if !page.chips.isEmpty {
                StudioFlow(spacing: CCSpace.space2) {
                    ForEach(page.chips) { chip in
                        StudioChip(chip: chip)
                    }
                }
                .padding(.top, CCSpace.space1)
                .accessibilityElement(children: .combine)
            }
            if !page.copies.isEmpty {
                copies
            }
            // What the page can write inside the app (CC-38): each opens a form or the
            // confirmation sheet.
            if !page.actions.isEmpty {
                CCTaskActionButtons(buttons: page.actions, actions: actions, size: .regular)
                    .padding(.top, CCSpace.space2)
            }
        }
    }

    /// A task's Copy prompt for Claude Code and Copy branch, after its chips (CC-35).
    private var copies: some View {
        StudioFlow(spacing: CCSpace.space2) {
            ForEach(page.copies) { copy in
                StudioCopyButton(copy: copy, isCopied: copied == copy.id) {
                    actions.perform(copy.action)
                    copied = copy.id
                }
            }
        }
        .padding(.top, CCSpace.space2)
    }
}

/// A button that puts a task's prompt or branch on the pasteboard, and says 'Copied' once it
/// has, as the console's does (CC-35).
struct StudioCopyButton: View {
    let copy: PageCopy
    let isCopied: Bool
    let press: () -> Void

    var body: some View {
        Button(action: press) {
            HStack(spacing: CCSpace.space2) {
                if isCopied {
                    CCIconView(.tick02).frame(width: CCStudioPage.iconSize, height: CCStudioPage.iconSize)
                }
                Text(isCopied ? copy.copied : copy.label)
            }
        }
        .buttonStyle(.cc(.outline, size: .small))
        .fixedSize()
        .help(copy.voiceOver)
        .accessibilityLabel(isCopied ? "\(copy.copied). \(copy.voiceOver)" : copy.voiceOver)
    }
}

/// A part of a page: its title, how many and its state, over a card of what it holds; a
/// part that is prose alone, a goal, under its title with no card.
struct StudioPageSection: View {
    let section: PageSection
    let actions: StudioActions
    /// What a list's Previous and Next turn it with (CC-72).
    var turn: @MainActor (ListTurn) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: CCSpace.space3) {
            HStack(alignment: .firstTextBaseline, spacing: CCSpace.space2) {
                Text(section.title)
                    .ccTextStyle(.h4)
                    .fixedSize(horizontal: false, vertical: true)
                if let count = section.count {
                    Text(count)
                        .ccTextStyle(.small, color: CCColor.textSecondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, CCSpace.space2)
                        .background(CCColor.bgElev3, in: Capsule())
                }
                if let chip = section.chip {
                    StudioChip(chip: chip)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            if section.isProse {
                StudioProse(blocks: section.blocks)
            } else {
                StudioCard {
                    ForEach(Array(section.blocks.enumerated()), id: \.offset) { index, block in
                        StudioPageBlock(block: block, isFirst: index == 0, actions: actions, turn: turn)
                    }
                }
                .environment(\.studioPlanSection, section.id)
            }
        }
    }
}

/// A part's prose, under its title as the console sets a goal: the text at the measure,
/// and what the part says when it has none.
struct StudioProse: View {
    let blocks: [PageBlock]

    var body: some View {
        VStack(alignment: .leading, spacing: CCSpace.space3) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                Text(Self.text(of: block))
                    .ccTextStyle(.body, color: Self.isEmpty(block) ? CCColor.textSecondary : CCColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: CCStudioPage.measure, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    static func text(of block: PageBlock) -> String {
        switch block {
        case .text(let text), .empty(let text): text
        default: ""
        }
    }

    static func isEmpty(_ block: PageBlock) -> Bool {
        if case .empty = block { return true }
        return false
    }
}

/// What a part of a page holds, one block of it.
struct StudioPageBlock: View {
    let block: PageBlock
    let isFirst: Bool
    let actions: StudioActions
    /// What a list's Previous and Next turn it with (CC-72).
    var turn: @MainActor (ListTurn) -> Void = { _ in }

    var body: some View {
        switch block {
        case .text(let text):
            Text(text)
                .ccTextStyle(.body, color: CCColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: CCStudioPage.measure, alignment: .leading)
                .padding(.horizontal, CCSpace.space4)
                .padding(.vertical, CCSpace.space3)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .facts(let facts):
            StudioFacts(facts: facts, actions: actions)
        case .subheading(let text):
            Text(text)
                .ccTextStyle(.micro, color: CCColor.textSecondary)
                .padding(.horizontal, CCSpace.space4)
                .padding(.top, isFirst ? CCSpace.space3 : CCSpace.space5)
                .padding(.bottom, CCSpace.space1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
        case .rows(let rows):
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                StudioPageRow(row: row, isFirst: index == 0, actions: actions)
            }
        case .empty(let text):
            StudioEmptyLine(text: text)
        case .more(let text):
            Text(text)
                .ccTextStyle(.small, color: CCColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, CCSpace.space4)
                .padding(.vertical, CCSpace.space2)
                .frame(maxWidth: .infinity, alignment: .leading)
        // CC-33
        case .search(let search):
            StudioPageSearch(search: search, actions: actions)
        case .choices(let choices):
            StudioChoices(choices: choices, isFirst: isFirst, actions: actions)
        case .pager(let pager):
            StudioPager(pager: pager, isFirst: isFirst, actions: actions)
        case .button(let button):
            StudioPageButton(button: button, isFirst: isFirst, actions: actions)
        // CC-41: StudioAdminBlocks.swift.
        case .writes(let buttons):
            StudioWrites(buttons: buttons, isFirst: isFirst, actions: actions)
        case .form(let form):
            StudioPageFormView(form: form, isFirst: isFirst, actions: actions)
        // CC-64: StudioHostsBlocks.swift.
        case .hostEntry(let entry):
            StudioHostEntry(entry: entry, isFirst: isFirst, actions: actions)
        // CC-72
        case .listPager(let pager):
            StudioListPager(pager: pager, isFirst: isFirst, turn: turn)
        // CC-82: StudioSetupBlocks.swift.
        case .snippet(let snippet):
            StudioSnippet(snippet: snippet, isFirst: isFirst, actions: actions)
        }
    }
}

/// Where a list's page is, and Previous and Next, each turning the list to its page through
/// the model (CC-72), as the history's pager opens its pages (CC-33). A step with no page to
/// go to is off.
struct StudioListPager: View {
    let pager: ListPager
    let isFirst: Bool
    let turn: @MainActor (ListTurn) -> Void

    var body: some View {
        HStack(spacing: CCSpace.space3) {
            Text(pager.label)
                .ccTextStyle(.small, color: CCColor.textSecondary)
                .monospacedDigit()
                .lineLimit(1)
                .accessibilityLabel(pager.voiceOver)
            Spacer(minLength: CCSpace.space4)
            step("Previous", to: pager.previous)
            step("Next", to: pager.next)
        }
        .padding(.horizontal, CCSpace.space4)
        .padding(.vertical, CCSpace.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { StudioDivider(isShown: !isFirst) }
    }

    private func step(_ label: String, to page: ListTurn?) -> some View {
        Button {
            if let page { turn(page) }
        } label: {
            Text(label)
        }
        .buttonStyle(.cc(.outline, size: .small))
        .fixedSize()
        .disabled(page == nil)
        .accessibilityLabel(pager.voiceOver(of: label))
    }
}

/// Labels and their values, two columns; a value that opens a page is a link.
struct StudioFacts: View {
    let facts: [PageFact]
    let actions: StudioActions

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: CCSpace.space4, verticalSpacing: CCSpace.space2) {
            ForEach(facts) { fact in
                GridRow {
                    Text(fact.label)
                        .ccTextStyle(.small, color: CCColor.textSecondary)
                        .lineLimit(1)
                        .fixedSize()
                        .accessibilityHidden(true)
                    if let place = fact.place {
                        Button {
                            actions.open(place)
                        } label: {
                            HStack(spacing: CCSpace.space1) {
                                Text(fact.value)
                                CCIconView(.arrowRight01).frame(width: CCStudioPage.iconSize, height: CCStudioPage.iconSize)
                            }
                            .ccTextStyle(.body, color: CCColor.primaryText)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(StudioLinkStyle())
                        .ccFocusRing(cornerRadius: CCRadius.radiusSm)
                        .accessibilityLabel(fact.voiceOver)
                    } else {
                        Text(fact.value)
                            .ccTextStyle(.body, color: CCColor.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel(fact.voiceOver)
                    }
                }
            }
        }
        .padding(.horizontal, CCSpace.space4)
        .padding(.vertical, CCSpace.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A row of a page's list: its mark, eyebrow, title, lines and paths, and its state. A row
/// that opens a page is a button, with the arrow the room's rows carry; a pending request
/// carries Approve and Deny under it, which open the confirmation sheet (CC-29): as the paired
/// Mac, or as the signed-in zone's owner (CC-37). No row decides in the console.
struct StudioPageRow: View {
    let row: PageRow
    let isFirst: Bool
    let actions: StudioActions

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let place = row.place {
                Button {
                    actions.open(place)
                } label: {
                    content(opens: true)
                }
                .buttonStyle(StudioRowStyle())
                .accessibilityLabel(row.voiceOver)
                .ccFocusRing(cornerRadius: CCRadius.radiusMd)
            } else {
                content(opens: false)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(row.voiceOver)
            }
            if !row.decisions.isEmpty {
                StudioDecisionButtons(decisions: row.decisions, actions: actions)
                    .padding(.horizontal, CCSpace.space4)
                    .padding(.bottom, CCSpace.space3)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            // CC-36: its pull requests and commits on github.com.
            if !row.links.isEmpty {
                StudioRowLinks(links: row.links, actions: actions)
                    .padding(.horizontal, CCSpace.space4)
                    .padding(.bottom, CCSpace.space3)
            }
            // An active plan's item's File a task… (CC-38).
            if !row.actions.isEmpty {
                CCTaskActionButtons(buttons: row.actions, actions: actions, size: .small)
                    .padding(.horizontal, CCSpace.space4)
                    .padding(.bottom, CCSpace.space3)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            // A plan's row steps (CC-39), as the page says them.
            StudioPlanRowSteps(row: row, actions: actions)
        }
        .padding(.leading, row.isIndented ? CCSpace.space8 : 0)
        .overlay(alignment: .top) { StudioDivider(isShown: !isFirst) }
    }

    private func content(opens: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: CCSpace.space3) {
            if let mark = row.mark {
                StudioMark(mark: mark)
            }
            VStack(alignment: .leading, spacing: CCSpace.space1) {
                if let eyebrow = row.eyebrow {
                    Text(eyebrow).ccTextStyle(.small, color: CCColor.textSecondary).lineLimit(1)
                }
                // CC-51: a line the console flags in a tone of its own.
                Text(row.title)
                    .ccTextStyle(.body, color: row.titleTone?.text ?? CCColor.textPrimary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(Array(row.lines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .ccTextStyle(.small, color: CCColor.textSecondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(Array(row.code.enumerated()), id: \.offset) { _, path in
                    Text(path)
                        .ccTextStyle(.mono, color: CCColor.textSecondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // CC-72: the console's card flags of the task the row shows, as its card sets
                // them under the title.
                if !row.flags.isEmpty {
                    StudioFlow(spacing: CCSpace.space1) {
                        ForEach(row.flags) { flag in
                            StudioChip(chip: flag)
                        }
                    }
                    .padding(.top, CCSpace.space1)
                }
            }
            .frame(maxWidth: CCStudioPage.measure, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            // CC-51: a file's zone, before how the board knows it.
            if let tag = row.tag {
                StudioChip(chip: tag)
            }
            if let chip = row.chip {
                StudioChip(chip: chip)
            }
            if opens {
                CCIconView(.arrowRight01)
                    .frame(width: CCStudioPage.iconSize, height: CCStudioPage.iconSize)
                    .foregroundStyle(CCColor.textTertiary)
            }
        }
        .padding(.horizontal, CCSpace.space4)
        .padding(.vertical, CCSpace.space3)
        .contentShape(Rectangle())
    }
}

/// A pending request's Approve and Deny (CC-29), a task's moves (CC-40), and a row's change of
/// an owner's administration (CC-41): Choose, Make owner, Remove, Revoke. Each opens the
/// confirmation sheet, through the Studio's one action for it, ``StudioActions/decide``:
/// nothing is sent from here, and nothing before Touch ID or the Mac's password passed in the
/// sheet.
struct StudioDecisionButtons: View {
    let decisions: [DecisionButton]
    let actions: StudioActions

    var body: some View {
        HStack(spacing: CCSpace.space2) {
            ForEach(decisions) { decision in
                Button {
                    actions.decide(decision.write)
                } label: {
                    Text(decision.text)
                }
                .buttonStyle(.cc(Self.variant(decision.emphasis), size: .small))
                .fixedSize()
                .accessibilityLabel(decision.voiceOver)
            }
        }
    }

    /// The design system's button for a decision's emphasis (CC-40).
    static func variant(_ emphasis: DecisionEmphasis) -> CCButtonStyle.Variant {
        switch emphasis {
        case .primary: .primary
        case .outline: .outline
        case .danger: .danger
        }
    }
}

/// A criterion's mark: the check in success where a person checked it, in info where the
/// hand-in declared it (CC-51), an empty ring where nobody has yet. The row's line says which
/// in words.
struct StudioMark: View {
    let mark: PageMark

    var body: some View {
        Group {
            switch mark {
            case .checked:
                CCIconView(.checkmarkCircle02).foregroundStyle(CCColor.success)
            case .declared:
                CCIconView(.checkmarkCircle02).foregroundStyle(CCColor.info)
            case .open:
                // A ring as wide as the icons' strokes, inside the icon's square as theirs are.
                Circle()
                    .strokeBorder(CCColor.textSecondary, lineWidth: CCFocusRing.width)
                    .padding(CCFocusRing.width)
            }
        }
        .frame(width: CCStudioPage.iconSize, height: CCStudioPage.iconSize)
        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - CCSpace.space1 }
        .accessibilityHidden(true)
    }
}

/// A short label in a soft capsule of its tone: a state, a priority, a topic.
struct StudioChip: View {
    let chip: Chip

    var body: some View {
        Text(chip.text)
            .ccTextStyle(.small, color: chip.tone.text)
            .lineLimit(1)
            .padding(.horizontal, CCSpace.space2)
            .background(chip.tone.ground, in: Capsule())
            .fixedSize()
            .accessibilityLabel(chip.voiceOver)
    }
}

extension PageTone {
    /// The chip's words.
    var text: Color {
        switch self {
        case .primary: CCColor.primaryText
        case .success: CCColor.success
        case .warning: CCColor.warning
        case .danger: CCColor.danger
        case .info: CCColor.info
        case .neutral: CCColor.textSecondary
        }
    }

    /// The chip's ground.
    var ground: Color {
        switch self {
        case .primary: CCColor.primarySoft
        case .success: CCColor.successSoft
        case .warning: CCColor.warningSoft
        case .danger: CCColor.dangerSoft
        case .info: CCColor.infoSoft
        case .neutral: CCColor.bgElev3
        }
    }
}

/// What a page says in place of its parts, as the empty room draws it: a centred column in
/// a dashed border, the icon on a tinted tile, the title and the line under it.
struct StudioPageEmpty: View {
    let empty: PageEmpty
    let icon: CCIcon

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusXl)
        VStack(spacing: 0) {
            CCIconView(icon)
                .frame(width: CCStudioPage.emptyIcon, height: CCStudioPage.emptyIcon)
                .foregroundStyle(CCColor.primaryText)
                .frame(width: CCStudioPage.emptyMark, height: CCStudioPage.emptyMark)
                .background(CCColor.primarySoft, in: RoundedRectangle(cornerRadius: CCRadius.radiusLg))
                .padding(.bottom, CCSpace.space3)
                .accessibilityHidden(true)
            Text(empty.title)
                .ccTextStyle(.h4)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(empty.text)
                .ccTextStyle(.small, color: CCColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, CCSpace.space2)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: CCStudioPage.emptyMeasure)
        .padding(.vertical, CCSpace.space10)
        .padding(.horizontal, CCSpace.space6)
        .frame(maxWidth: .infinity)
        .overlay { shape.strokeBorder(CCColor.border, style: CCStudioPage.emptyBorder) }
    }
}

/// Lays its views out in lines, as text wraps: as many on a line as fit its width, the rest
/// on the next. The page's chips: a task's topics run past one line at the smallest window.
struct StudioFlow: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let lines = self.lines(of: subviews, in: proposal.width ?? .infinity)
        let height = lines.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(lines.count - 1, 0))
        let width = lines.map(\.width).max() ?? 0
        return CGSize(width: proposal.width.map { min($0, width) } ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in lines(of: subviews, in: bounds.width) {
            var x = bounds.minX
            for (index, size) in zip(line.indices, line.sizes) {
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += line.height + spacing
        }
    }

    private struct Line {
        var indices: [Int] = []
        var sizes: [CGSize] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func lines(of subviews: Subviews, in width: CGFloat) -> [Line] {
        var lines: [Line] = []
        var line = Line()
        for (index, subview) in subviews.enumerated() {
            var size = subview.sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            if !line.indices.isEmpty, line.width + spacing + size.width > width {
                lines.append(line)
                line = Line()
            }
            line.width += (line.indices.isEmpty ? 0 : spacing) + size.width
            line.height = max(line.height, size.height)
            line.indices.append(index)
            line.sizes.append(size)
        }
        if !line.indices.isEmpty { lines.append(line) }
        return lines
    }
}
