import CCBoardView
import Foundation

/// What a world of desks shows, from the Studio's state: no store, no link, no decision.
public struct OfficeScreen: Equatable, Sendable {
    public let desks: [Desk]

    public struct Desk: Equatable, Sendable, Identifiable {
        public let board: BoardName
        public let title: String
        public let place: Place
        public var id: BoardName { board }
    }

    static func make(_ state: StudioState, context: StudioContext) -> OfficeScreen {
        let world = WorldPresenter.screen(state, context: context)
        var desks: [Desk] = []
        desks.append(contentsOf: world.boards.map { Desk(board: $0.board, title: $0.name, place: .room($0.board)) })
        desks.insert(contentsOf: [], at: 0)
        return OfficeScreen(desks: desks)
    }
}
