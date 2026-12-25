import CCCoreLink
import CCFixtures
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// Pairing with a one-time link from the console's From the board (CC-36), against a
/// scripted core: the link goes to the core in the one request that hands it over and
/// nowhere else, the field forgets it at once, and the key it holds takes the way a code's
/// key takes, into the Keychain.
@MainActor @Suite struct LinkPairingTests {
    nonisolated static let base = "https://dash.commitcycle.com"
    let board = BoardName(tenant: "pow", repo: "cc-app")!
    let core = ScriptedPairingCore()
    let link = PairingFixtures.link

    func makeFlow(_ store: MemoryKeyStore) -> PairingFlow {
        PairingFlow(core: core, store: store, base: Self.base, label: { "CC for Mac · Mac15,6 · 2026-11-30" })
    }

    func paired(key: String, board: String = "pow/cc-app") -> Result<PairWait.Result, any Error> {
        let parts = board.split(separator: "/").map(String.init)
        return .success(PairWait.Result(pairing: "pairing-1", status: .paired, tenant: parts[0], repo: parts[1], key: key))
    }

    @Test func theLinkIsHandedToTheCoreOnceTheFieldForgetsItAndItsKeyIsStoredForTheBoardItWasFor() async throws {
        let store = MemoryKeyStore()
        let flow = makeFlow(store)
        flow.boardText = "cycle connect \(link)"
        #expect(flow.screen.actions.map(\.operation) == [.pairWithLink])
        // Return in the field pairs with the link.
        flow.submit()
        #expect(flow.boardText.isEmpty)
        try await waitUntil(flow) { $0 == .collecting(pairing: "pairing-1") }
        // The flow shows the pairing first, then waits on it: the wait comes a moment later.
        let deadline = ContinuousClock.now + .seconds(5)
        while !core.calls.contains("pair.wait pairing-1") {
            try #require(ContinuousClock.now < deadline, "the core was never asked to wait: \(core.calls)")
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(core.tickets == [link])
        #expect(core.calls == ["pair.ticket \(Self.base)", "pair.wait pairing-1"])
        #expect(!core.calls.contains { $0.contains("pair_") })

        core.endWait(paired(key: "ccm_linked", board: "pow/commitcycle"))
        let other = BoardName(tenant: "pow", repo: "commitcycle")!
        try await waitUntil(flow) { if case .paired = $0 { true } else { false } }
        // The board the link was for, which the person never typed: no "rather than".
        #expect(flow.phase == .paired(other, typed: other, replaced: 0))
        #expect(store.values == ["pow/commitcycle": "ccm_linked"])
        #expect(flow.screen.notices.first?.detail == "Its key is in this Mac's Keychain, and CC reads the board with it.")
        #expect(core.calls.last == "boards.set")
    }

    @Test func aLinkThatIsNotWholeIsNeverHandedToTheCore() async throws {
        let flow = makeFlow(MemoryKeyStore())
        flow.boardText = "cycle connect pair_3f9c"
        flow.perform(.pairWithLink)
        #expect(flow.phase == .invalidBoard("cycle connect pair_3f9c"))
        #expect(flow.screen.field?.error?.contains("pair_") == false)
        #expect(core.calls.isEmpty && core.tickets.isEmpty)
        // A board's name typed instead offers a code again.
        flow.boardText = "pow/cc-app"
        #expect(flow.phase == .empty && flow.screen.actions.map(\.operation) == [.askForCode])
    }

    @Test func aLinkTheCoreRefusesOrTheBoardNoLongerKnowsSaysSoWithoutTheLink() async throws {
        let flow = makeFlow(MemoryKeyStore())
        core.answerTicket(.failure(CoreProcess.Failure.refused(CoreError(code: .invalidParams, message: "params.ticket is not in the expected form"))))
        flow.boardText = link
        flow.submit()
        try await waitUntil(flow) { if case .ticketRefused = $0 { true } else { false } }
        #expect(flow.phase == .ticketRefused(message: "params.ticket is not in the expected form", used: false))

        core.answerTicket(.success(PairTicket.Result(status: .waiting, pairing: "pairing-1")))
        flow.boardText = link
        flow.submit()
        try await waitUntil(flow) { $0 == .collecting(pairing: "pairing-1") }
        core.endWait(.success(PairWait.Result(pairing: "pairing-1", status: .gone, message: "That link has already been used or has expired.")))
        try await waitUntil(flow) { $0 == .ticketRefused(message: "That link has already been used or has expired.", used: true) }
        #expect(flow.screen.notices.first?.title == "That link can no longer be used.")

        flow.boardText = link
        flow.submit()
        try await waitUntil(flow) { $0 == .collecting(pairing: "pairing-1") }
        core.endWait(.success(PairWait.Result(pairing: "pairing-1", status: .failed, message: "That link is not a connection invite.")))
        try await waitUntil(flow) { $0 == .ticketRefused(message: "That link is not a connection invite.", used: false) }
    }

    @Test func aKeyLostOnTheWayIsSaidWithTheMachineToRemoveAndTheMenuLeavesItShown() async throws {
        let flow = makeFlow(MemoryKeyStore())
        flow.boardText = link
        flow.submit()
        try await waitUntil(flow) { $0 == .collecting(pairing: "pairing-1") }
        core.endWait(.success(PairWait.Result(pairing: "pairing-1", status: .lost, message: "That pairing was already collected.")))
        try await waitUntil(flow) { $0 == .ticketLost(.answerLost("That pairing was already collected.")) }
        // The menu's Pair a board… leaves it, as it leaves a code's lost key.
        flow.showPairing()
        #expect(flow.phase == .ticketLost(.answerLost("That pairing was already collected.")))
        // CC-41: no console link any more; the notice says where the machine is revoked, and
        // Pair a board is the one button.
        #expect(flow.screen.actions.map(\.operation) == [.pairAnother])

        // The core gone while it collected: the key may have gone with it.
        flow.perform(.pairAnother)
        flow.boardText = link
        flow.submit()
        try await waitUntil(flow) { $0 == .collecting(pairing: "pairing-1") }
        core.endWait(.failure(CoreProcess.Failure.refused(CoreError(code: .unknownPairing, message: "No pairing pairing-1."))))
        try await waitUntil(flow) { $0 == .ticketLost(.coreStopped) }
    }

    @Test func whileTheKeyIsCollectedTheMenuBringsTheViewForwardAsItStands() async throws {
        core.hold("pair.ticket")
        let flow = makeFlow(MemoryKeyStore())
        flow.boardText = link
        flow.submit()
        #expect(flow.phase == .collecting(pairing: nil) && flow.phase.isUnderWay)
        flow.showPairing()
        flow.showUnpair(board)
        #expect(flow.phase == .collecting(pairing: nil))
        core.letGo("pair.ticket")
    }
}

/// Export (CC-36), against a core that answers as the test says: the parts are joined in
/// order, checked against what the core read, handed to the save panel and let go of.
@MainActor @Suite struct ExporterTests {
    let board = BoardName(tenant: "pow", repo: "cc-app")!

    func model() -> StudioModel {
        StudioModel(links: PairingFixtures.console!, appearance: AppearanceStore(holding: .system), actions: .none)
    }

    @Test func thePartsAreJoinedCheckedAndHandedToTheSavePanelAndTheExportIsLetGoOf() async throws {
        let text = "# pow/cc-app\n\n## CC-1 · The zones · 🦊\n\nDone\n"
        let core = ExportCore(text: text, partUnits: 7)
        let model = model()
        final class Saved: @unchecked Sendable { var exports: [BoardExporter.Export] = [] }
        let saved = Saved()
        var seen: [BoardExportStatus?] = []
        model.observe { seen.append(model.state.exports[StudioFixtures.ccApp]) }
        let exporter = BoardExporter(core: core, model: model) { export in
            saved.exports.append(export)
            return .saved(export.filename)
        }
        exporter.export(board)
        // A second press while it works asks for nothing more.
        exporter.export(board)
        await exporter.exportsOver()
        #expect(saved.exports == [BoardExporter.Export(filename: "cc-app-board.md", data: Data(text.utf8))])
        #expect(model.state.exports[board] == .saved("cc-app-board.md"))
        #expect(seen.first == .exporting)
        #expect(core.calls.first == "export.start pow/cc-app" && core.calls.last == "export.close export-1")
        #expect(core.calls.filter { $0.hasPrefix("export.start") }.count == 1)
        #expect(core.calls.filter { $0.hasPrefix("export.part") } == (0..<core.parts).map { "export.part export-1 \($0)" })
    }

    @Test func aSavePanelClosedWithoutSavingSaysNothingAndAFailureSaysWhy() async throws {
        let model = model()
        let canceled = BoardExporter(core: ExportCore(text: "# x\n", partUnits: 100), model: model) { _ in .canceled }
        canceled.export(board)
        await canceled.exportsOver()
        #expect(model.state.exports[board] == nil)

        let unwritten = BoardExporter(core: ExportCore(text: "# x\n", partUnits: 100), model: model) { _ in .failed("The disk is full.") }
        unwritten.export(board)
        await unwritten.exportsOver()
        #expect(model.state.exports[board] == .failed("The disk is full."))
    }

    @Test func anExportTheCoreCouldNotReadOrWhosePartsDoNotAddUpIsNeverSaved() async throws {
        let model = model()
        var asked = 0
        let save: @MainActor (BoardExporter.Export) async -> BoardExporter.Saved = { _ in
            asked += 1
            return .saved("x.md")
        }
        let old = ExportCore(text: "", partUnits: 1)
        old.start = ExportStart.Result(status: .failed, message: "pow/cc-app predates the export. Update it.")
        let first = BoardExporter(core: old, model: model, save: save)
        first.export(board)
        await first.exportsOver()
        #expect(model.state.exports[board] == .failed("pow/cc-app predates the export. Update it."))

        let short = ExportCore(text: "# pow/cc-app\n", partUnits: 4)
        short.lies = true
        let second = BoardExporter(core: short, model: model, save: save)
        second.export(board)
        await second.exportsOver()
        #expect(model.state.exports[board] == .failed("The export's parts did not add up to what the core read: export it again."))
        #expect(short.calls.last == "export.close export-1")

        let gone = ExportCore(text: "# pow/cc-app\n", partUnits: 4)
        gone.partFails = CoreProcess.Failure.refused(CoreError(code: .unknownExport, message: "This core holds no export export-1 with a part 1."))
        let third = BoardExporter(core: gone, model: model, save: save)
        third.export(board)
        await third.exportsOver()
        #expect(model.state.exports[board] == .failed("This core holds no export export-1 with a part 1."))
        #expect(gone.calls.last == "export.close export-1")

        let none = BoardExporter(core: nil, model: model, save: save)
        none.export(board)
        await none.exportsOver()
        #expect(model.state.exports[board] == .failed("CC's core has not started."))
        #expect(asked == 0)
    }

    @Test func theSavePanelSuggestsTheBoardsFileNameOnlyWhenAFileCanSafelyHaveIt() async throws {
        for (name, suggested) in [
            ("cc-app-board.md", "cc-app-board.md"), ("../etc/passwd.md", "board-export.md"), ("x.txt", "board-export.md"),
            (".hidden.md", "board-export.md"), ("a b.md", "board-export.md"), ("é.md", "board-export.md"),
            (String(repeating: "a", count: 98) + ".md", "board-export.md"),
        ] {
            let core = ExportCore(text: "# x\n", partUnits: 100)
            core.filename = name
            let result = await BoardExporter.read(board, from: core)
            #expect((try? result.get().filename) == suggested, "\(name)")
        }
    }
}

/// A core that holds one export of `text`, cut into parts of `partUnits` UTF-16 units as the
/// core cuts it, and notes every call.
final class ExportCore: CoreCalling, @unchecked Sendable {
    private let lock = NSLock()
    let text: String
    let pieces: [String]
    var start: ExportStart.Result?
    var filename = "cc-app-board.md"
    /// Says one byte more than the parts hold.
    var lies = false
    var partFails: (any Error)?
    private var log: [String] = []

    init(text: String, partUnits: Int) {
        self.text = text
        var pieces: [String] = []
        var rest = Substring(text)
        while !rest.isEmpty {
            var piece = ""
            while let next = rest.first, piece.utf16.count + String(next).utf16.count <= partUnits || piece.isEmpty {
                piece.append(next)
                rest.removeFirst()
            }
            pieces.append(piece)
        }
        self.pieces = pieces.isEmpty ? [""] : pieces
    }

    var parts: Int { pieces.count }
    var calls: [String] { lock.locked { log } }

    func call<Method: CoreMethod>(_ method: Method.Type, _ params: Method.Params?, timeout: Duration) async throws -> Method.Result {
        switch params {
        case let start as ExportStart.Params:
            lock.locked { log.append("export.start \(start.board)") }
            let answer =
                self.start
                ?? ExportStart.Result(
                    export: "export-1", status: .ready, filename: filename, bytes: text.utf8.count + (lies ? 1 : 0), parts: pieces.count)
            return answer as! Method.Result
        case let part as ExportPart.Params:
            lock.locked { log.append("export.part \(part.export) \(part.part)") }
            if let partFails, part.part == 1 { throw partFails }
            return ExportPart.Result(export: part.export, part: part.part, text: pieces[part.part]) as! Method.Result
        case let close as ExportClose.Params:
            lock.locked { log.append("export.close \(close.export)") }
            return ExportClose.Result(export: close.export, closed: true) as! Method.Result
        default:
            throw CancellationError()
        }
    }
}
