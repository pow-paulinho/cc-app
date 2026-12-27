import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// The core, as a child process of the app.
///
/// Started with an allowlisted environment (``CoreEnvironment``), spoken to in
/// JSON lines over its stdin and stdout, and ended by closing its stdin: the core
/// exits when its input ends. The system closes that pipe when the app exits or
/// dies, so the core does not outlive the app.
///
/// The core writes nothing to stdout but answers. A line there that answers no
/// request the app sent (not JSON, no id, or an id the app never used) means
/// something else is speaking through the core: every pending request fails,
/// every later request fails too, and the core is ended. An answer of the wrong
/// shape fails only its own request.
public final class CoreProcess: @unchecked Sendable {
    public enum Failure: Error, Equatable, Sendable {
        case alreadyStarted
        case notStarted
        /// The app closed the core's input with ``stop()``.
        case stopped
        /// The core exited, with this status, before it answered.
        case ended(status: Int32)
        case timedOut
        /// The core's stdout carried a line that answers no request the app sent,
        /// or an answer of the wrong shape.
        case unexpectedOutput(String)
        /// The core answered with an error.
        case refused(CoreError)
    }

    public let executable: URL
    let environment: [String: String]
    let workingDirectory: URL

    private let process = Process()
    private let stdinPipe = Pipe()
    private let stdoutPipe = Pipe()
    private let stderrPipe = Pipe()
    private let writeLock = NSLock()
    /// Read and written under `writeLock`: once the input is closed, nothing more is written to it.
    private var inputClosed = false

    // Everything below is read and written under `lock`.
    private let lock = NSLock()
    private var framer = LineFramer()
    private var waiting: [Int: CheckedContinuation<Data, any Error>] = [:]
    private var exitWaiters: [CheckedContinuation<Int32, Never>] = []
    /// The highest id sent so far. Ids run from 1, so an answer's id must be in 1...lastId.
    private var lastId = 0
    private var started = false
    private var stopped = false
    private var outputClosed = false
    private var exitStatus: Int32?
    private var conversationOver = false
    private var violation: String?
    private var stderrTail = Data()
    private var errorOutputClosed = false

    /// A core that will start with the app's environment, filtered by ``CoreEnvironment``.
    public convenience init(
        executable: URL,
        appEnvironment: [String: String] = ProcessInfo.processInfo.environment,
        workingDirectory: URL = URL(fileURLWithPath: "/")
    ) {
        self.init(
            executable: executable,
            environment: CoreEnvironment.filtered(appEnvironment),
            workingDirectory: workingDirectory
        )
    }

    /// A core that will start with exactly `environment`. Tests use it to show what the filter prevents.
    init(executable: URL, environment: [String: String], workingDirectory: URL) {
        self.executable = executable
        self.environment = environment
        self.workingDirectory = workingDirectory
    }

    public var processIdentifier: Int32 { process.processIdentifier }

    public var isRunning: Bool { process.isRunning }

    /// The core's exit status, once it has exited.
    public var terminationStatus: Int32? {
        lock.lock()
        defer { lock.unlock() }
        return exitStatus
    }

    /// The last few kilobytes the core wrote to stderr, for a message when it fails.
    public var standardErrorTail: String {
        lock.lock()
        defer { lock.unlock() }
        return String(decoding: stderrTail, as: UTF8.self)
    }

    public func start() throws {
        lock.lock()
        defer { lock.unlock() }
        guard !started else { throw Failure.alreadyStarted }

        // A write to a core that has just exited must fail, not end the app.
        signal(SIGPIPE, SIG_IGN)

        process.executableURL = executable
        process.arguments = []
        process.environment = environment
        process.currentDirectoryURL = workingDirectory
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.terminationHandler = { [weak self] process in
            self?.processDidExit(status: process.terminationStatus)
        }
        try process.run()
        started = true

        Self.readToEnd(stdoutPipe.fileHandleForReading, named: "cc-core stdout") { [weak self] bytes in
            self?.received(bytes)
        } atEnd: { [weak self] in
            self?.outputDidClose()
        }
        Self.readToEnd(stderrPipe.fileHandleForReading, named: "cc-core stderr") { [weak self] bytes in
            self?.keepStandardError(bytes)
        } atEnd: { [weak self] in
            self?.errorOutputDidClose()
        }
    }

    /// Reads one of the core's outputs to its end, on a thread of its own: each read is
    /// handed on in order, then the end once.
    ///
    /// Not with a readability handler, which reads through a dispatch read source. On
    /// Linux, libdispatch's epoll backend can free such a source's registration on the
    /// source's own queue, as it acknowledges the hang-up of a pipe whose writer exited,
    /// while its manager thread is still handling that hang-up: the manager thread then
    /// reads freed memory, and the process crashes in `_dispatch_event_loop_drain`, or
    /// deletes the registration of whatever descriptor now has the old number. Every core
    /// that exits hangs up both its pipes, and the tests start hundreds.
    ///
    /// The thread holds the handle until the read ends, so its descriptor is never closed
    /// while a read may still use it, and holds nothing else: a core that outlives its
    /// ``CoreProcess`` is read to its end and its output dropped.
    private static func readToEnd(
        _ handle: FileHandle, named name: String,
        each: @escaping @Sendable (Data) -> Void, atEnd: @escaping @Sendable () -> Void
    ) {
        let thread = Thread {
            withExtendedLifetime(handle) {
                let descriptor = handle.fileDescriptor
                var buffer = [UInt8](repeating: 0, count: 64 * 1024)
                while true {
                    let count = buffer.withUnsafeMutableBytes { read(descriptor, $0.baseAddress, $0.count) }
                    if count > 0 {
                        each(Data(buffer[..<count]))
                    } else if count < 0, errno == EINTR {
                        continue
                    } else {
                        // The end of the output, or a read that failed: nothing more comes either way.
                        break
                    }
                }
            }
            atEnd()
        }
        thread.name = name
        thread.start()
    }

    /// Asks the core who it is, naming this app's protocol, which the core refuses if it
    /// speaks another.
    @concurrent
    public func hello(timeout: Duration = .seconds(5)) async throws -> HelloResult {
        try await call(Hello.self, Hello.Params(), timeout: timeout)
    }

    /// How much longer than the time a request states the app waits for its answer. The
    /// core's deadline starts when it reads the line, a little after the app wrote it, so
    /// its own typed `timeout` comes first.
    static let answerMargin: Duration = .seconds(1)

    /// Sends one request and waits for its answer.
    ///
    /// The request states `timeout`, held between 100 ms and 60 s, and the core answers
    /// with the error `timeout` when its work outlasts it. The app waits ``answerMargin``
    /// longer, counted from when the request has been written, which happens off the
    /// caller's actor (see ``request(_:id:timeout:)``), then fails with
    /// ``Failure/timedOut``. An error answer throws ``Failure/refused(_:)``; an answer of
    /// the wrong shape, or with a field this app does not know, fails this request alone
    /// with ``Failure/unexpectedOutput(_:)``.
    @concurrent
    public func call<Method: CoreMethod>(
        _ method: Method.Type, _ params: Method.Params?, timeout: Duration = .seconds(10)
    ) async throws -> Method.Result {
        let milliseconds = Self.milliseconds(timeout)
        let id = nextId()
        let request = CoreRequest<Method>(id: id, params: params, timeoutMs: milliseconds)
        let line = try await self.request(
            CoreMessages.encode(request), id: id, timeout: .milliseconds(milliseconds) + Self.answerMargin)
        do {
            return try CoreMessages.result(of: method, from: line)
        } catch let refusal as CoreError {
            throw Failure.refused(refusal)
        } catch {
            // A session has no prefix to redact (CC-37): an answer that may carry one is not quoted.
            if Method.resultHasUnmarkedSecret {
                throw Failure.unexpectedOutput("an answer to \(Method.name) this app cannot read")
            }
            // Redacted: the answer that hands a key over carries one.
            throw Failure.unexpectedOutput(CoreMessages.redacted(String(decoding: line.prefix(200), as: UTF8.self)))
        }
    }

    /// A duration as the whole milliseconds a request may state: 100 to 60,000. Its
    /// seconds are held to 0...60 before they are multiplied, so no duration overflows.
    static func milliseconds(_ duration: Duration) -> Int {
        let (seconds, attoseconds) = duration.components
        let milliseconds = min(max(seconds, 0), 60) * 1000 + attoseconds / 1_000_000_000_000_000
        return Int(min(max(milliseconds, 100), 60_000))
    }

    /// What the core wrote to stderr before it exited. Waits up to `limit` for its stderr
    /// to close, as it does when the core exits, so that a line written just before the
    /// exit is not missed. Machine keys and pairing tokens are cut out.
    public func standardErrorAtExit(within limit: Duration = .milliseconds(250)) async -> String {
        let deadline = ContinuousClock.now + limit
        while !isErrorOutputClosed, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
        return CoreMessages.redacted(standardErrorTail)
    }

    private var isErrorOutputClosed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return errorOutputClosed
    }

    /// Closes the core's stdin. The core exits when it reads the end of its input.
    ///
    /// A write in progress finishes first. ``stopAndWait(timeout:)`` waits for one
    /// only until its deadline.
    public func stop() {
        markStopped()
        writeLock.lock()
        closeInput()
        writeLock.unlock()
    }

    private func markStopped() {
        lock.lock()
        stopped = true
        lock.unlock()
    }

    /// Call with `writeLock` held.
    private func closeInput() {
        if !inputClosed {
            inputClosed = true
            try? stdinPipe.fileHandleForWriting.close()
        }
    }

    /// Ends the core with SIGKILL, for a core that did not exit when its input closed.
    ///
    /// Not SIGTERM: an ignored SIGTERM survives exec, and bun keeps it ignored. A child
    /// can also inherit a mask that blocks SIGTERM from the thread that started it: on
    /// Linux, libdispatch's worker threads block nearly every signal, and the shell
    /// stand-ins in the tests keep that mask, though bun clears it. SIGKILL can be
    /// neither blocked nor ignored.
    public func forceStop() {
        guard process.isRunning else { return }
        _ = kill(process.processIdentifier, SIGKILL)
    }

    /// Waits for the core to exit, up to `timeout`. Returns whether it did.
    public func waitForExit(timeout: Duration) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while terminationStatus == nil {
            if ContinuousClock.now >= deadline { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    /// Closes the core's input and blocks up to `timeout` while it exits; past that,
    /// ends it with ``forceStop()``. For the app's last moments, when no task will
    /// run again. Returns false if it had to end the core itself.
    ///
    /// A write in progress holds the input, which closes only once the write is done.
    /// If the write is still under way at the deadline, the core is ended with its
    /// input open, and the input closes with the app. A core that has already exited
    /// is reported at once, its input left to close with the app.
    @discardableResult
    public func stopAndWait(timeout: Duration) -> Bool {
        let deadline = ContinuousClock.now + timeout
        markStopped()
        // A core that does not read holds a write, and with it the input, forever: wait
        // for it only until the deadline. The lock is polled against that deadline, not
        // awaited until a date, since a date follows the wall clock, which can be set.
        // A process that shares the core's input can hold the write after the core has
        // exited, so each pass also looks for the exit.
        while !writeLock.try() {
            if hasExited { return true }
            guard ContinuousClock.now < deadline else {
                forceStop()
                return false
            }
            Thread.sleep(forTimeInterval: 0.001)
        }
        closeInput()
        writeLock.unlock()
        while ContinuousClock.now < deadline {
            if hasExited { return true }
            Thread.sleep(forTimeInterval: 0.005)
        }
        forceStop()
        return false
    }

    /// Whether the core has exited, or was never started. Foundation can report the
    /// exit a moment before ``terminationStatus`` is set.
    private var hasExited: Bool { terminationStatus != nil || !process.isRunning }

    /// Waits until the core exits, and returns its status. Call it after ``start()``.
    /// Once this returns, ``terminationStatus`` holds the same status.
    public func exited() async -> Int32 {
        await withCheckedContinuation { (continuation: CheckedContinuation<Int32, Never>) in
            lock.lock()
            if let exitStatus {
                lock.unlock()
                continuation.resume(returning: exitStatus)
                return
            }
            exitWaiters.append(continuation)
            lock.unlock()
        }
    }

    // MARK: - Requests and answers

    private func nextId() -> Int {
        lock.lock()
        defer { lock.unlock() }
        lastId += 1
        return lastId
    }

    /// Sends one request line and waits for the answer with the same id. Internal so tests can choose the id.
    ///
    /// The line is written synchronously inside this call, on the cooperative-pool
    /// thread that runs it (it is `@concurrent`, so never on a MainActor caller's
    /// actor), and `timeout` starts once the write returns: a line bigger than the pipe
    /// holds, sent to a core that does not read, holds that pool thread, and the
    /// caller's await, until the core, or a process that shares its input, reads or
    /// closes it. The app's requests are a few hundred bytes, and a pipe holds 64 KB.
    @concurrent
    func request(_ line: Data, id: Int, timeout: Duration) async throws -> Data {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, any Error>) in
            lock.lock()
            let refusal: Failure?
            if !started {
                refusal = .notStarted
            } else if let violation {
                refusal = .unexpectedOutput(violation)
            } else if stopped {
                refusal = .stopped
            } else if conversationOver, let exitStatus {
                refusal = .ended(status: exitStatus)
            } else {
                refusal = nil
                waiting[id] = continuation
                lastId = max(lastId, id)
            }
            lock.unlock()
            if let refusal {
                continuation.resume(throwing: refusal)
                return
            }

            // A write fails when the core has exited or closed its input. Its exit,
            // or the timeout, then answers for this request.
            writeLock.lock()
            if !inputClosed {
                try? stdinPipe.fileHandleForWriting.write(contentsOf: line)
            }
            writeLock.unlock()

            Task { [weak self] in
                try? await Task.sleep(for: timeout)
                self?.fail(id, with: .timedOut)
            }
        }
    }

    private func fail(_ id: Int, with failure: Failure) {
        lock.lock()
        let continuation = waiting.removeValue(forKey: id)
        lock.unlock()
        continuation?.resume(throwing: failure)
    }

    private func received(_ bytes: Data) {
        var resumes: [(CheckedContinuation<Data, any Error>, Result<Data, any Error>)] = []
        var foreign = false
        lock.lock()
        if violation == nil {
            do {
                for line in try framer.append(bytes) {
                    // An answer carries the id of a request this app sent. Anything else,
                    // JSON or not, is not the core speaking.
                    guard let envelope = try? JSONDecoder().decode(Envelope.self, from: line),
                          let id = envelope.id, id >= 1, id <= lastId
                    else {
                        violation = String(decoding: line.prefix(200), as: UTF8.self)
                        break
                    }
                    // An answer nobody waits for any more (its request timed out) is dropped.
                    if let continuation = waiting.removeValue(forKey: id) {
                        resumes.append((continuation, .success(line)))
                    }
                }
            } catch {
                violation = "a line longer than \(framer.maxLineLength) bytes"
            }
            if let violation {
                foreign = true
                for continuation in waiting.values {
                    resumes.append((continuation, .failure(Failure.unexpectedOutput(violation))))
                }
                waiting.removeAll()
            }
        }
        lock.unlock()
        for (continuation, result) in resumes {
            continuation.resume(with: result)
        }
        if foreign {
            // Whatever is speaking through the core is not the core: end it. The kill
            // comes first, since closing the input waits for a write in progress, and a
            // speaker that does not read never lets one finish.
            forceStop()
            stop()
        }
    }

    private func keepStandardError(_ bytes: Data) {
        lock.lock()
        defer { lock.unlock() }
        stderrTail.append(bytes)
        if stderrTail.count > 4096 {
            stderrTail = Data(stderrTail.suffix(4096))
        }
    }

    private func errorOutputDidClose() {
        lock.lock()
        errorOutputClosed = true
        lock.unlock()
    }

    private func outputDidClose() {
        lock.lock()
        outputClosed = true
        lock.unlock()
        failPendingIfEnded()
    }

    private func processDidExit(status: Int32) {
        // The status is recorded before the waiters resume: that order is what lets
        // exited() promise that terminationStatus is set once it returns.
        lock.lock()
        exitStatus = status
        let waiters = exitWaiters
        exitWaiters.removeAll()
        lock.unlock()
        for waiter in waiters {
            waiter.resume(returning: status)
        }
        failPendingIfEnded()
        // Output ends when the core exits, so its last answers are read before the
        // requests still waiting fail. If something else holds the pipe open, stop
        // waiting for it shortly after.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            self?.failPendingIfEnded(evenIfOutputIsOpen: true)
        }
    }

    /// Once the core has exited and its output has been read to the end, fails every request still waiting.
    private func failPendingIfEnded(evenIfOutputIsOpen: Bool = false) {
        lock.lock()
        guard let status = exitStatus, outputClosed || evenIfOutputIsOpen else {
            lock.unlock()
            return
        }
        conversationOver = true
        let pending = Array(waiting.values)
        waiting.removeAll()
        lock.unlock()
        for continuation in pending {
            continuation.resume(throwing: Failure.ended(status: status))
        }
    }
}
