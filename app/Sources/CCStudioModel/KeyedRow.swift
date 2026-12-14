import Foundation

/// A row of a list as the window keys it: by the row's own id, so that keyboard focus and
/// the VoiceOver cursor stay on a task when a read moves it, and Return opens the task the
/// person chose. An id the list has given already, which a board should never send, is
/// keyed with its place as well, so that every key in the list is still its own.
public struct KeyedRow<Row: Identifiable>: Identifiable {
    public struct ID: Hashable {
        /// The row's own id.
        public let row: Row.ID
        /// The row's place in the list, for an id given before it; nil for the first.
        public let place: Int?
    }

    public let id: ID
    /// The row's place in the list.
    public let offset: Int
    public let row: Row
}

extension KeyedRow: Sendable where Row: Sendable, Row.ID: Sendable {}
extension KeyedRow.ID: Sendable where Row.ID: Sendable {}
extension KeyedRow: Equatable where Row: Equatable {}

extension Array where Element: Identifiable {
    /// The rows, each keyed by its id, and by its place too when its id came before.
    public var keyed: [KeyedRow<Element>] {
        var seen: Set<Element.ID> = []
        return enumerated().map { offset, row in
            let place = seen.insert(row.id).inserted ? nil : offset
            return KeyedRow(id: KeyedRow.ID(row: row.id, place: place), offset: offset, row: row)
        }
    }
}
