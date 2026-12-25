import Foundation

/// Reads the output of a recording for what the results need to say about it: how many lines
/// it holds, whether it went to the alternate screen, and the control sequences the criteria
/// are about. It reads the bytes as a stream, so a sequence split across two records counts
/// once, and it interprets nothing else.
///
/// "Lines" are line feeds in the output. A long line the terminal wraps is one line here and
/// several rows in the terminal, so the terminal's own count after the replay is recorded too.
public struct OutputScanner: Sendable {
    public struct Summary: Codable, Sendable, Equatable {
        public var outputBytes = 0
        public var lineFeeds = 0
        /// DECSET of 47, 1047 or 1049: the program drew on the alternate screen.
        public var alternateScreenEntries = 0
        /// DECSET and DECRST 2026, synchronized output begun and ended.
        public var synchronizedUpdateBegins = 0
        public var synchronizedUpdateEnds = 0
        /// DECRQM for mode 2026, `CSI ? 2026 $ p`: the program asked whether the terminal
        /// supports synchronized output.
        public var synchronizedOutputQueries = 0
        /// The mouse modes the program turned on (DECSET 1000, 1002, 1003, 1005, 1006, 1015,
        /// 1016), each listed once, in ascending order.
        public var mouseModesSet: [Int] = []
        /// `CSI 3 J`, which erases the scrollback, and RIS, `ESC c`, which resets everything.
        public var scrollbackErases = 0
        public var fullResets = 0

        public var enteredAlternateScreen: Bool { alternateScreenEntries > 0 }
    }

    private enum State: Sendable {
        case ground
        case escape
        case csi
    }

    public private(set) var summary = Summary()
    private var state = State.ground
    private var sequence: [UInt8] = []
    private static let mouseModes: Set<Int> = [1000, 1002, 1003, 1005, 1006, 1015, 1016]
    private static let alternateScreenModes: Set<Int> = [47, 1047, 1049]
    /// Longer sequences are not ones the scanner looks for; they are dropped as they run.
    private static let longestSequence = 64

    public init() {}

    public mutating func scan<Bytes: Sequence>(_ bytes: Bytes) where Bytes.Element == UInt8 {
        for byte in bytes {
            summary.outputBytes += 1
            if byte == 0x0A { summary.lineFeeds += 1 }
            switch state {
            case .ground:
                if byte == 0x1B { state = .escape }
            case .escape:
                switch byte {
                case 0x5B:  // [
                    state = .csi
                    sequence.removeAll(keepingCapacity: true)
                case 0x63:  // c
                    summary.fullResets += 1
                    state = .ground
                case 0x1B:
                    state = .escape
                default:
                    state = .ground
                }
            case .csi:
                switch byte {
                case 0x20...0x3F:
                    if sequence.count < Self.longestSequence {
                        sequence.append(byte)
                    } else {
                        state = .ground
                    }
                case 0x40...0x7E:
                    finish(final: byte)
                    state = .ground
                case 0x1B:
                    state = .escape
                default:
                    // A control character inside a CSI sequence: xterm executes it and goes
                    // on, which no sequence the scanner counts depends on.
                    break
                }
            }
        }
    }

    private mutating func finish(final: UInt8) {
        let text = String(decoding: sequence, as: UTF8.self)
        switch final {
        case 0x68, 0x6C:  // h, l
            guard text.hasPrefix("?") else { return }
            let set = final == 0x68
            for mode in text.dropFirst().split(separator: ";").compactMap({ Int($0) }) {
                if Self.alternateScreenModes.contains(mode), set {
                    summary.alternateScreenEntries += 1
                }
                if mode == 2026 {
                    if set { summary.synchronizedUpdateBegins += 1 } else { summary.synchronizedUpdateEnds += 1 }
                }
                if Self.mouseModes.contains(mode), set, !summary.mouseModesSet.contains(mode) {
                    summary.mouseModesSet.append(mode)
                    summary.mouseModesSet.sort()
                }
            }
        case 0x70:  // p
            if text == "?2026$" { summary.synchronizedOutputQueries += 1 }
        case 0x4A:  // J
            if text == "3" { summary.scrollbackErases += 1 }
        default:
            break
        }
    }
}

extension ScriptRecording {
    /// Scans every output record, in order.
    public func scanOutput() -> OutputScanner.Summary {
        var scanner = OutputScanner()
        for record in records where record.direction == .output {
            scanner.scan(bytes(of: record))
        }
        return scanner.summary
    }

    /// The span between the first and the last record, in seconds.
    public var durationSeconds: Double {
        guard let first = records.first, let last = records.last else { return 0 }
        return max(0, last.time - first.time)
    }

    public var inputRecordCount: Int { records.lazy.filter { $0.direction == .input }.count }

    /// Whether `needle` occurs anywhere in the output. The find check uses it to prove the
    /// literal it plants is not already in the recording.
    public func outputContains(_ needle: [UInt8]) -> Bool {
        guard !needle.isEmpty else { return true }
        // A match can span records, so the search keeps the tail of the previous record.
        var carry: [UInt8] = []
        for record in records where record.direction == .output {
            let chunk = carry + Array(bytes(of: record))
            if chunk.count >= needle.count {
                var index = 0
                while index + needle.count <= chunk.count {
                    if chunk[index] == needle[0], chunk[index..<index + needle.count].elementsEqual(needle) {
                        return true
                    }
                    index += 1
                }
            }
            carry = Array(chunk.suffix(needle.count - 1))
        }
        return false
    }
}
