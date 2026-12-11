import Foundation

/// Cuts the bytes read from a pipe into lines.
///
/// A pipe hands over whatever has arrived: half a message, or two at once. The
/// framer keeps what it has not yet seen the end of, and returns each complete
/// line without its newline (or its carriage return and newline). Blank lines are
/// not messages and are skipped.
///
/// A line may not exceed `maxLineLength` bytes. Past that, `append` throws and the
/// framer's state is no longer meaningful: the caller stops reading that pipe.
public struct LineFramer: Sendable {
    public struct LineTooLong: Error, Equatable, Sendable {
        public let limit: Int
    }

    public let maxLineLength: Int
    private var pending = Data()

    public init(maxLineLength: Int = 1 << 20) {
        self.maxLineLength = maxLineLength
    }

    /// Adds bytes from the pipe and returns every line they complete, in order.
    public mutating func append(_ bytes: Data) throws -> [Data] {
        pending.append(bytes)
        var lines: [Data] = []
        var start = pending.startIndex
        while let newline = pending[start...].firstIndex(of: 0x0A) {
            var line = pending[start..<newline]
            if line.last == 0x0D { line = line.dropLast() }
            guard line.count <= maxLineLength else { throw LineTooLong(limit: maxLineLength) }
            if !line.isEmpty { lines.append(Data(line)) }
            start = pending.index(after: newline)
        }
        pending = Data(pending[start...])
        // A carriage return at the end may be waiting for its newline: it is not part of the line.
        let waitingLength = pending.last == 0x0D ? pending.count - 1 : pending.count
        guard waitingLength <= maxLineLength else { throw LineTooLong(limit: maxLineLength) }
        return lines
    }

    /// Bytes received after the last newline, still waiting for the rest of their line.
    public var remainder: Data { pending }
}
