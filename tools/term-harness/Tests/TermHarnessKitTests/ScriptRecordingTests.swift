import Foundation
import Testing

@testable import TermHarnessKit

@Suite struct ScriptRecordingTests {
    static let sample: [(direction: ScriptRecording.Direction, time: Double, bytes: [UInt8])] = [
        (.start, 1_700_000_000.0, []),
        (.output, 1_700_000_000.25, Array("hello\r\n".utf8)),
        (.input, 1_700_000_001.5, Array("secret".utf8)),
        (.output, 1_700_000_002.0, Array("\u{1B}[?1049h".utf8)),
        (.end, 1_700_000_003.0, []),
    ]

    @Test func readsWhatItWrites() throws {
        let recording = try ScriptRecording(data: ScriptRecording.encode(Self.sample))
        #expect(recording.records.map(\.direction) == [.start, .output, .input, .output, .end])
        #expect(recording.records[1].seconds == 1_700_000_000)
        #expect(recording.records[1].microseconds == 250_000)
        #expect(Array(recording.bytes(of: recording.records[1])) == Array("hello\r\n".utf8))
        #expect(recording.outputRecords.count == 2)
        #expect(recording.inputRecordCount == 1)
        #expect(recording.durationSeconds == 3.0)
    }

    /// A header written in big-endian order: script.c's swapstamp() reads it by its direction.
    @Test func readsTheOtherByteOrder() throws {
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) }
        }
        append(UInt64(3))
        append(UInt64(42))
        append(UInt32(7))
        append(ScriptRecording.Direction.output.rawValue)
        data.append(contentsOf: Array("abc".utf8))
        let recording = try ScriptRecording(data: data)
        #expect(recording.records.count == 1)
        #expect(recording.records[0].direction == .output)
        #expect(recording.records[0].seconds == 42)
        #expect(recording.records[0].microseconds == 7)
        #expect(Array(recording.bytes(of: recording.records[0])) == Array("abc".utf8))
    }

    @Test func readsASliceWithItsOwnIndices() throws {
        let whole = Data([0xFF, 0xFF]) + ScriptRecording.encode(Self.sample)
        let slice = whole[2...]
        let recording = try ScriptRecording(data: slice)
        #expect(Array(recording.bytes(of: recording.records[1])) == Array("hello\r\n".utf8))
    }

    @Test func refusesATruncatedHeader() {
        let data = ScriptRecording.encode(Self.sample) + Data(repeating: 0, count: 10)
        #expect(throws: ScriptRecording.ParseError.truncatedHeader(offset: ScriptRecording.encode(Self.sample).count)) {
            try ScriptRecording(data: data)
        }
    }

    @Test func refusesALengthPastTheEnd() {
        let data = ScriptRecording.encode([(.output, 1, Array("abcdef".utf8))]).dropLast(2)
        #expect(throws: ScriptRecording.ParseError.lengthPastEnd(offset: 0, length: 6)) {
            try ScriptRecording(data: Data(data))
        }
    }

    @Test func refusesAnUnknownDirection() {
        var data = ScriptRecording.encode([(.output, 1, [])])
        data[20] = 0x78  // 'x'
        #expect(throws: ScriptRecording.ParseError.unknownDirection(offset: 0, value: 0x78)) {
            try ScriptRecording(data: data)
        }
    }

    @Test func refusesAnEmptyFile() {
        #expect(throws: ScriptRecording.ParseError.empty) { try ScriptRecording(data: Data()) }
    }

    @Test func loadsAFileMapped() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("term-harness-\(UUID().uuidString).rec")
        try ScriptRecording.encode(Self.sample).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let recording = try ScriptRecording.load(contentsOf: url)
        #expect(recording.records.count == 5)
    }

    @Test func findsANeedleAcrossRecords() throws {
        let recording = try ScriptRecording(
            data: ScriptRecording.encode([
                (.output, 1, Array("term-har".utf8)),
                (.input, 2, Array("ness-in-input".utf8)),
                (.output, 3, Array("ness".utf8)),
            ]))
        #expect(recording.outputContains(Array("term-harness".utf8)))
        // Input records are never searched, or replayed.
        #expect(!recording.outputContains(Array("in-input".utf8)))
        #expect(!recording.outputContains(Array("absent".utf8)))
    }
}
