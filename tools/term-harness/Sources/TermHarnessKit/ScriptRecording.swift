import Foundation

/// A session recorded by macOS's `script -r`, read the way `script -p` plays it back.
///
/// The format is what Apple's script.c writes (shell_cmds-329, `record()` and
/// `playback()`; its man page says only that -r records "input, output, and
/// timestamping"): a series of records, each a 24-byte header followed by its bytes.
///
///     uint64_t scr_len;        bytes that follow the header
///     uint64_t scr_sec;        gettimeofday() when the bytes arrived: seconds ...
///     uint32_t scr_usec;       ... and microseconds
///     uint32_t scr_direction;  's' start, 'o' output, 'i' input, 'e' end
///
/// The header is written in the recording machine's byte order, and the direction tells
/// it: a direction above 0xff was written in the other order, and every field is swapped,
/// as `swapstamp()` does. 's' and 'e' carry no bytes. 'o' is what the program wrote to the
/// terminal, which the harness replays. 'i' is what the person typed or pasted: the harness
/// never replays it, never prints it and keeps only how many such records there were.
///
/// The recording says nothing about the terminal's size: record.sh writes it next to the
/// recording (see `RecordingSidecar`).
public struct ScriptRecording: Sendable {
    public enum Direction: UInt32, Sendable, Codable {
        case start = 0x73  // 's'
        case end = 0x65  // 'e'
        case input = 0x69  // 'i'
        case output = 0x6F  // 'o'
    }

    public struct Record: Sendable, Equatable {
        public var direction: Direction
        public var seconds: UInt64
        public var microseconds: UInt32
        /// Where the record's bytes are in `ScriptRecording.data`.
        public var payload: Range<Int>

        /// When the record was written, in seconds since 1970.
        public var time: Double { Double(seconds) + Double(microseconds) / 1_000_000 }
    }

    public enum ParseError: Error, Equatable, CustomStringConvertible {
        case truncatedHeader(offset: Int)
        case lengthPastEnd(offset: Int, length: UInt64)
        case unknownDirection(offset: Int, value: UInt32)
        case empty

        public var description: String {
            switch self {
            case .truncatedHeader(let offset):
                return "the recording ends inside a record header at byte \(offset)"
            case .lengthPastEnd(let offset, let length):
                return "the record at byte \(offset) says it holds \(length) bytes, more than the file has left"
            case .unknownDirection(let offset, let value):
                return "the record at byte \(offset) has direction \(value), which script -r never writes"
            case .empty:
                return "the recording holds no record"
            }
        }
    }

    public static let headerSize = 24

    /// The whole file. Read memory-mapped by `load(contentsOf:)`, so a large recording costs
    /// the process no memory of its own and stays out of its phys_footprint.
    public let data: Data
    public let records: [Record]

    public init(data: Data) throws(ParseError) {
        self.data = data
        self.records = try Self.parse(data)
    }

    /// Maps the file rather than reading it.
    public static func load(contentsOf url: URL) throws -> ScriptRecording {
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        return try ScriptRecording(data: data)
    }

    public var outputRecords: [Record] { records.filter { $0.direction == .output } }

    /// The bytes of one record.
    public func bytes(of record: Record) -> Data {
        data[data.startIndex + record.payload.lowerBound..<data.startIndex + record.payload.upperBound]
    }

    static func parse(_ data: Data) throws(ParseError) -> [Record] {
        var records: [Record] = []
        let count = data.count
        var offset = 0
        // Data from a slice keeps its parent's indices; the parser works in offsets.
        let base = data.startIndex
        func u64(_ at: Int, swapped: Bool) -> UInt64 {
            var value: UInt64 = 0
            for index in 0..<8 {
                value |= UInt64(data[base + at + index]) << (8 * UInt64(index))
            }
            return swapped ? value.byteSwapped : value
        }
        func u32(_ at: Int, swapped: Bool) -> UInt32 {
            var value: UInt32 = 0
            for index in 0..<4 {
                value |= UInt32(data[base + at + index]) << (8 * UInt32(index))
            }
            return swapped ? value.byteSwapped : value
        }
        while offset < count {
            guard count - offset >= headerSize else { throw .truncatedHeader(offset: offset) }
            let rawDirection = u32(offset + 20, swapped: false)
            let swapped = rawDirection > 0xFF
            let direction = swapped ? rawDirection.byteSwapped : rawDirection
            let length = u64(offset, swapped: swapped)
            let seconds = u64(offset + 8, swapped: swapped)
            let microseconds = u32(offset + 16, swapped: swapped)
            guard let known = Direction(rawValue: direction) else {
                throw .unknownDirection(offset: offset, value: direction)
            }
            let start = offset + headerSize
            guard length <= UInt64(count - start) else {
                throw .lengthPastEnd(offset: offset, length: length)
            }
            let end = start + Int(length)
            records.append(Record(direction: known, seconds: seconds, microseconds: microseconds, payload: start..<end))
            offset = end
        }
        guard !records.isEmpty else { throw .empty }
        return records
    }

    /// Writes records in the format `script -r` writes, little-endian as on every Mac it
    /// runs on. For the tests, and for a stand-in recording a person can replay to try the
    /// harness without recording a session.
    public static func encode(_ records: [(direction: Direction, time: Double, bytes: [UInt8])]) -> Data {
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        for record in records {
            let seconds = UInt64(record.time.rounded(.down))
            let microseconds = UInt32(((record.time - Double(seconds)) * 1_000_000).rounded())
            append(UInt64(record.bytes.count))
            append(seconds)
            append(min(microseconds, 999_999))
            append(record.direction.rawValue)
            data.append(contentsOf: record.bytes)
        }
        return data
    }
}
