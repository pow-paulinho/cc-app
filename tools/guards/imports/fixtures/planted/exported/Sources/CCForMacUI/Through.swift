import CCPairing

// CCPairing imports CCBoardView without @_exported: it does not pass it on.
let flow: PairingFlow? = nil
let view: BoardView? = nil // expect: BoardView import CCBoardView
