import Foundation

/// A world that asks the core itself, as a world may not: the core reads the boards for the
/// Studio, which hands a world its state.
enum Ask {
    static func ask() {
        _ = CoreSupervisor.self // expect: names CoreSupervisor
        _ = CCCoreLink.BoardReader.self // expect: names CCCoreLink
        _ = StudioLink.self // expect: names StudioLink
        _ = PairStart.self // expect: names PairStart
    }

    /// A world's own core, the middle of what it draws, is its own.
    struct CoreGlow {}
    struct PairOfDesks {}
}
