import CCDesign
import CCSessions
import CCStudioModel
import CCTokens
import SwiftUI

/// A session's terminal in the app (CC-61): the herdr-core terminal the session runs in, as a
/// viewer that types, with the place's words around it when none runs. The core names the
/// attach; this view runs exactly that, and passes on to it only what SwiftTerm hands it for the
/// person: their keys and their paste. Closing it, or quitting the app, ends the attach, and
/// the session runs on in herdr-core; opening it again attaches again.
///
///     SessionTerminal(terminal: session.terminal) { try await core.terminalAttach($0) }
public struct SessionTerminal: View {
    private let terminal: String
    private let attach: SessionTerminalModel.Attach

    /// The terminal of the session whose herdr-core terminal is `terminal`, as the sessions view
    /// names it, asking the core through `attach`.
    public init(terminal: String, attach: @escaping SessionTerminalModel.Attach) {
        self.terminal = terminal
        self.attach = attach
    }

    public var body: some View {
        // A place of its own for each terminal: another terminal is another attach.
        SessionTerminalPlace(terminal: terminal, attach: attach)
            .id(terminal)
    }
}

/// The place of a session's terminal showing one of its notices, as it does while no terminal
/// runs in it: it asks the core nothing and starts nothing, and its button does nothing. The
/// catalog draws each notice so (CC-61).
public struct SessionTerminalStill: View {
    private let notice: SessionTerminalNotice

    public init(_ notice: SessionTerminalNotice) {
        self.notice = notice
    }

    public var body: some View {
        // The button shows for a notice that has one, as the place shows it, and does nothing.
        SessionTerminalWords(notice: notice, reopen: {})
            .sessionTerminalGround()
    }
}

extension View {
    /// The ground of the terminal's place: the whole place, on bg-solid.
    fileprivate func sessionTerminalGround() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(CCColor.bgSolid)
    }
}

/// Passes the model's changes on to SwiftUI.
@MainActor
final class SessionTerminalObserver: ObservableObject {
    let model: SessionTerminalModel

    init(terminal: String, attach: @escaping SessionTerminalModel.Attach) {
        model = SessionTerminalModel(terminal: terminal, attach: attach)
        model.onChange = { [weak self] in self?.objectWillChange.send() }
    }
}

/// The place for one terminal: the terminal while the attach runs, and words when none does.
struct SessionTerminalPlace: View {
    @StateObject private var observer: SessionTerminalObserver

    init(terminal: String, attach: @escaping SessionTerminalModel.Attach) {
        _observer = StateObject(wrappedValue: SessionTerminalObserver(terminal: terminal, attach: attach))
    }

    var body: some View {
        let model = observer.model
        ZStack {
            switch model.screen {
            case .attached(let launch):
                TerminalPane(launch: launch, model: model)
            case .asking(let notice):
                SessionTerminalWords(notice: notice, reopen: nil)
            case .closed(let notice):
                SessionTerminalWords(notice: notice) { model.open() }
            }
        }
        .sessionTerminalGround()
        .onAppear { model.open() }
        .onDisappear { model.close() }
    }
}

/// What the place says when no terminal runs in it: why, and, when the person can, the button
/// that opens it again.
struct SessionTerminalWords: View {
    let notice: SessionTerminalNotice
    let reopen: (@MainActor () -> Void)?

    init(notice: SessionTerminalNotice, reopen: (@MainActor () -> Void)?) {
        self.notice = notice
        self.reopen = reopen
    }

    var body: some View {
        VStack(spacing: CCSpace.space2) {
            Text(notice.title)
                .ccTextStyle(.h4)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let text = notice.text {
                Text(text)
                    .foregroundStyle(CCColor.textSecondary)
                    .ccTextStyle(.small)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let label = notice.reopen, let reopen {
                Button(label) { reopen() }
                    .buttonStyle(.cc(.outline, size: .small))
                    .padding(.top, CCSpace.space3)
            }
        }
        .multilineTextAlignment(.center)
        .padding(CCSpace.space6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }
}

/// The terminal of one attach, in SwiftUI: made when the attach starts, and ending it when
/// SwiftUI takes it away.
struct TerminalPane: NSViewRepresentable {
    let launch: TerminalLaunch
    let model: SessionTerminalModel

    func makeNSView(context: Context) -> TerminalHost {
        let host = TerminalHost(launch: launch)
        let model = self.model
        host.onEnded = { [weak model] status in model?.ended(status: status) }
        host.onFailedToStart = { [weak model] in model?.failedToStart() }
        host.onWindowClose = { [weak model] in model?.close() }
        host.start()
        return host
    }

    func updateNSView(_ host: TerminalHost, context: Context) {}

    static func dismantleNSView(_ host: TerminalHost, coordinator: ()) {
        host.stop()
    }
}
