public struct CCPoint: Sendable {
    public init() {}
}

open class CCShape {
    public init() {}
}

public final class CCCircle: CCShape {}

public enum CCIcon: String, Sendable {
    case close
}

public indirect enum CCPath {
    case end
}

public protocol CCThemed {}

public actor CCRegistry {}

public typealias CCPoints = [CCPoint]

package struct CCTool {
    package init() {}
}

@MainActor
public struct CCScreen {}

@available(macOS 13, *)
public struct CCLater {}

@propertyWrapper
public struct CCClamped {
    public var wrappedValue: Double
    public init(wrappedValue: Double) { self.wrappedValue = wrappedValue }
}

public struct CCError: Error {}
