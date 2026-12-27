// CCDesign's own CCIcon does not make CCTokens' CCPoint its own.
enum CCIcon {
    case local
}

let point: CCPoint? = nil // expect: CCPoint import CCTokens

private struct Row {}
