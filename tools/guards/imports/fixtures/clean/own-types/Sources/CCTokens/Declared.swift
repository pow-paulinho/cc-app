// Every kind of type a module declares, used in its own files with no import.
public enum CCIcon: String, Sendable {
    case close
}

public struct CCPoint: Sendable {
    public var x: Double
}

open class CCShape {}

public protocol CCThemed {}

public actor CCRegistry {}

public typealias CCPoints = [CCPoint]

package struct CCTool {}

struct CCHelper {}

private struct CCHidden {}

let hidden = CCHidden()
