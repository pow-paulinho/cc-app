import CCStudioModel
import Testing

/// The keys the window gives a list's rows: a task's id, wherever a read puts it.
@Suite struct KeyedRowTests {
    struct Task: Identifiable, Equatable {
        let id: String
        let title: String
    }

    @Test func aRowKeepsItsKeyWhenAReadMovesIt() {
        let first = [Task(id: "CC-1", title: "One"), Task(id: "CC-2", title: "Two"), Task(id: "CC-3", title: "Three")]
        let moved = [first[2], first[0], first[1]]
        func key(_ id: String, in rows: [Task]) -> KeyedRow<Task>.ID? {
            rows.keyed.first { $0.row.id == id }?.id
        }
        for id in ["CC-1", "CC-2", "CC-3"] {
            #expect(key(id, in: first) == key(id, in: moved), "\(id)")
        }
        #expect(moved.keyed.map(\.offset) == [0, 1, 2])
        #expect(moved.keyed.map(\.row) == moved)
    }

    @Test func anIdGivenTwiceIsKeyedByItsPlaceToo() {
        let rows = [Task(id: "CC-1", title: "One"), Task(id: "CC-2", title: "Two"), Task(id: "CC-1", title: "Again")]
        let keys = rows.keyed.map(\.id)
        #expect(Set(keys).count == 3)
        #expect(keys.map(\.place) == [nil, nil, 2])
        #expect(keys.map(\.row) == ["CC-1", "CC-2", "CC-1"])
    }
}
