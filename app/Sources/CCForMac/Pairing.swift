import AppKit
import CCCoreLink
import CCForMacUI
import CCPairing
import CCStudioModel
import Darwin

/// CC's address: where boards are paired, read and revoked, and where the console is.
enum CCAddress {
    static let base = "https://dash.commitcycle.com"
}

/// The Mac's model, as its hardware names it (`hw.model`, such as Mac15,6): the only thing
/// the console's label says of this Mac besides the day it paired.
enum MacModel {
    static var current: String {
        var size = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 else { return "Mac" }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctlbyname("hw.model", &bytes, &size, nil, 0) == 0 else { return "Mac" }
        return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }
}

/// The pairing view's window, and the flow behind it: the menu's Pair a board… and
/// Unpair… open it, and the onboarding's pair step shows the same flow. The flow stays
/// while the window closes, so a key the board hands over after that is still stored.
@MainActor
final class AppPairing {
    let flow: PairingFlow
    /// The flow's views: the pairing window's, and the onboarding's pair step.
    let views: PairingViews
    private let windows: CCWindowController

    init(core: any PairingCore, keys: any KeyStore, windows: CCWindowController, keysChanged: @escaping @MainActor () -> Void) {
        self.windows = windows
        flow = PairingFlow(
            core: core, store: keys, base: CCAddress.base,
            label: { MachineLabel.make(model: MacModel.current, date: Date()) })
        views = PairingViews(flow)
        // Confirm the code and Open Machines go to the Studio (CC-41): the app sets them.
        flow.close = { [weak windows] in windows?.close(CCPairingPage.screen) }
        flow.keysChanged = keysChanged
    }

    /// The menu's Pair a board….
    func showPairing() {
        flow.showPairing()
        show()
    }

    /// CC-75: Pair a board with `board` typed in, from a sheet's offer once the board was made:
    /// the person still asks for a code.
    func showPairing(_ board: BoardName) {
        flow.showPairing(board)
        show()
    }

    /// The menu's Unpair… for a board.
    func showUnpair(_ board: BoardName) {
        flow.showUnpair(board)
        show()
    }

    private func show() {
        let views = views
        windows.show(CCPairingPage.screen) { CCPairingView(model: views.view()) }
    }
}

/// A core for the flow when the build has none: every request fails as one to a core that
/// never started.
struct NoCore: PairingCore {
    func pairStart(base: String, label: String, timeout: Duration) async throws -> PairStart.Result {
        throw CoreSupervisor.Failure.notStarted
    }

    func pairTicket(base: String, ticket: String, timeout: Duration) async throws -> PairTicket.Result {
        throw CoreSupervisor.Failure.notStarted
    }

    func pairWait(_ pairing: String, timeout: Duration) async throws -> PairWait.Result {
        throw CoreSupervisor.Failure.notStarted
    }

    func pairCancel(_ pairing: String, timeout: Duration) async throws -> PairCancel.Result {
        throw CoreSupervisor.Failure.notStarted
    }

    func pairRevoke(base: String, key: String, timeout: Duration) async throws -> PairRevoke.Result {
        throw CoreSupervisor.Failure.notStarted
    }

    func boardsChanged(timeout: Duration) async throws -> [BoardState] {
        throw CoreSupervisor.Failure.notStarted
    }
}
