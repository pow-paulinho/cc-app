import CCCoreLink
import Foundation
import Testing

/// The compiled core, and stand-ins for it.
enum Fixtures {
    /// The compiled core, when the run names it in CC_CORE_BIN. Its tests are skipped otherwise.
    static var realCore: URL? {
        guard let path = ProcessInfo.processInfo.environment["CC_CORE_BIN"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path)
    }

    static func directory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cc-pairing-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// A stand-in core: a shell script run with the core's filtered environment.
    ///
    /// Written through a descriptor that closes on exec. The tests start processes in
    /// parallel, and one started while the script was open for writing would keep that
    /// descriptor, so that starting the script fails with "Text file busy".
    static func fakeCore(_ script: String) throws -> URL {
        let url = try directory().appendingPathComponent("fake-core")
        let bytes = Array(("#!/bin/sh\n" + script + "\n").utf8)
        let descriptor = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o755)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(descriptor) }
        var written = 0
        while written < bytes.count {
            let count = bytes[written...].withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
            guard count > 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            written += count
        }
        return url
    }
}

/// The stub board, compiled from core/test/stub-board-main.ts, when the run names it in
/// CC_STUB_BOARD_BIN. It serves on this machine's loopback, says where on its first line,
/// and takes commands on stdin, which do what the person and the network do: approve a
/// code in the console, let it expire, lose the answer that hands a key over, or answer
/// the next request with a status of the test's.
struct StubBoard {
    static var executable: URL? {
        guard let path = ProcessInfo.processInfo.environment["CC_STUB_BOARD_BIN"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path)
    }

    struct Hello: Decodable {
        let base: String
        let key: String
    }

    struct Pairing: Decodable, Equatable {
        let code: String
        let label: String?
        let board: String?
        let collected: Bool
    }

    struct Request: Decodable {
        let method: String
        let path: String
    }

    let process: Process
    let input: Pipe
    let lines: Lines
    let base: String
    /// The key pow/cc-app takes, which a core handed it reads the board with.
    let key: String

    static func start() async throws -> StubBoard {
        let url = try #require(executable)
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        let lines = Lines(output)
        process.executableURL = url
        process.environment = CoreEnvironment.filtered(ProcessInfo.processInfo.environment)
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let hello = try JSONDecoder().decode(Hello.self, from: try await lines.next())
        return StubBoard(process: process, input: input, lines: lines, base: hello.base, key: hello.key)
    }

    /// Sends one command, and answers the stub's line for it.
    @discardableResult
    func send(_ command: String) async throws -> String {
        try input.fileHandleForWriting.write(contentsOf: Data((command + "\n").utf8))
        return String(decoding: try await lines.next(), as: UTF8.self)
    }

    /// The person types the code in the console, for `board`.
    func approve(_ code: String, for board: String = "pow/cc-app") async throws {
        #expect(try await send(#"{"approve":{"code":"\#(code)","board":"\#(board)"}}"#) == #"{"ok":true}"#)
    }

    /// The code's ten minutes end now.
    func expire(_ code: String) async throws {
        #expect(try await send(#"{"expire":{"code":"\#(code)"}}"#) == #"{"ok":true}"#)
    }

    /// The answer that hands the code's key over is lost on the way.
    func dropCollect(_ code: String) async throws {
        #expect(try await send(#"{"drop_collect":{"code":"\#(code)"}}"#) == #"{"ok":true}"#)
    }

    /// Answers the next request of `method` whose path starts with `path` with `status`.
    func next(_ method: String, _ path: String, status: Int, body: String? = nil) async throws {
        let body = body.map { #","body":\#($0)"# } ?? ""
        #expect(try await send(#"{"next":{"path":"\#(path)","method":"\#(method)","status":\#(status)\#(body)}}"#) == #"{"ok":true}"#)
    }

    /// The credential a core reads pow/cc-app with, as the Keychain hands it over.
    var credential: BoardCredential {
        BoardCredential(tenant: "pow", repo: "cc-app", base: base, key: key)
    }

    /// A task moves to `state`, and the board writes the move's event.
    func move(task: String, to state: String) async throws {
        #expect(try await send(#"{"move":{"task":"\#(task)","state":"\#(state)"}}"#) == #"{"ok":true}"#)
    }

    /// A task asks for access to a zone: a pending request, and the board's event for it.
    func request(_ id: String, task: String, zone: String) async throws {
        #expect(try await send(#"{"add_request":{"id":"\#(id)","task":"\#(task)","zone":"\#(zone)"}}"#) == #"{"ok":true}"#)
    }

    /// One of the board's own events, as the board words it, dated `ago` seconds before now
    /// (CC-32): the task moves to `state` first, and the request named is decided.
    func event(
        task: String, type: String, reason: String, state: String? = nil, request: (id: String, state: String)? = nil,
        ago: TimeInterval = 0
    ) async throws {
        var fields: [String: Any] = ["task": task, "type": type, "reason": reason, "ago_ms": Int(ago * 1_000)]
        if let state { fields["state"] = state }
        if let request { fields["request"] = ["id": request.id, "state": request.state] }
        let line = String(decoding: try JSONSerialization.data(withJSONObject: ["board_event": fields], options: [.sortedKeys]), as: UTF8.self)
        #expect(try await send(line) == #"{"ok":true}"#)
    }

    /// The gate issues a task's grant, ending at `expires`, and the board writes its event.
    func grant(_ task: String, expires: String) async throws {
        #expect(try await send(#"{"set_grant":{"task":"\#(task)","expires":"\#(expires)"}}"#) == #"{"ok":true}"#)
    }

    /// Whether the key opens a board.
    func opens(_ key: String) async throws -> Bool {
        try await send(#"{"live":{"key":"\#(key)"}}"#) == #"{"live":true}"#
    }

    func pairings() async throws -> [Pairing] {
        struct Answer: Decodable { let pairings: [Pairing] }
        return try JSONDecoder().decode(Answer.self, from: Data(try await send(#"{"pairings":true}"#).utf8)).pairings
    }

    /// Every request the stub has answered.
    func requests() async throws -> [Request] {
        struct Answer: Decodable { let requests: [Request] }
        return try JSONDecoder().decode(Answer.self, from: Data(try await send(#"{"requests":true}"#).utf8)).requests
    }

    /// Closes its input, which ends it.
    func stop() {
        try? input.fileHandleForWriting.close()
    }
}

/// The lines a child process writes to its stdout, as they come.
final class Lines: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()
    private var lines: [Data] = []

    init(_ pipe: Pipe) {
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let bytes = handle.availableData
            if bytes.isEmpty {
                handle.readabilityHandler = nil
            } else {
                self?.received(bytes)
            }
        }
    }

    private func received(_ bytes: Data) {
        lock.locked {
            buffer.append(bytes)
            while let end = buffer.firstIndex(of: 0x0A) {
                lines.append(Data(buffer[buffer.startIndex..<end]))
                buffer = Data(buffer[(end + 1)...])
            }
        }
    }

    /// The next line, waiting up to `limit` for it.
    func next(within limit: Duration = .seconds(10)) async throws -> Data {
        let deadline = ContinuousClock.now + limit
        while true {
            if let line = lock.locked({ lines.isEmpty ? nil : lines.removeFirst() }) { return line }
            try #require(ContinuousClock.now < deadline, "the stub board wrote no line")
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}
