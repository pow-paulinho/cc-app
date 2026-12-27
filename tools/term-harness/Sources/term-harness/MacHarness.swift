// The AppKit half of the harness: only a Mac compiles it. Everything it decides is computed
// by TermHarnessKit, which Linux builds and tests; this half opens the window, keeps the
// clocks and reads what only macOS can tell.

#if canImport(AppKit)
    import AppKit
    import Darwin
    import QuartzCore
    import SwiftTerm
    import TermHarnessKit

    /// Starts AppKit for one run and ends the process with the run's status.
    enum MacHarness {
        static func replay(_ options: ReplayOptions) -> Never {
            run { await ReplayRun(options: options).run() }
        }

        static func attach(_ options: AttachOptions) -> Never {
            run { await AttachRun(options: options).run() }
        }

        /// Called from main.swift's top-level code, which runs on the main thread.
        private static func run(_ body: @escaping @MainActor () async -> Int32) -> Never {
            MainActor.assumeIsolated {
                let app = NSApplication.shared
                // A regular app, with a Dock icon, so its window can be frontmost and key.
                app.setActivationPolicy(.regular)
                let delegate = LaunchDelegate(body: body)
                app.delegate = delegate
                withExtendedLifetime(delegate) {
                    app.run()
                }
            }
            // app.run() returns only if something stopped the app before the run ended.
            exit(70)
        }
    }

    @MainActor
    final class LaunchDelegate: NSObject, NSApplicationDelegate {
        private let body: @MainActor () async -> Int32

        init(body: @escaping @MainActor () async -> Int32) {
            self.body = body
        }

        func applicationDidFinishLaunching(_ notification: Notification) {
            let body = self.body
            Task { @MainActor in
                let status = await body()
                exit(status)
            }
        }
    }

    /// The clock every Mac-side timestamp is in: CACurrentMediaTime, the seconds of
    /// mach_absolute_time, which is also the clock of the display link's timestamps.
    func now() -> Double { CACurrentMediaTime() }

    /// Waits on the main actor, letting the run loop run, until `condition` holds or the time
    /// is up. Returns whether it held.
    @MainActor
    func waitUntil(timeout: Double, poll: Double = 0.01, _ condition: () -> Bool) async -> Bool {
        let deadline = now() + timeout
        while !condition() {
            if now() >= deadline { return false }
            try? await Task.sleep(nanoseconds: UInt64(poll * 1_000_000_000))
        }
        return true
    }

    @MainActor
    func pause(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    func log(_ message: String) {
        FileHandle.standardError.write(Data("term-harness: \(message)\n".utf8))
    }

    /// Counts frames SwiftTerm finished drawing. TerminalView.onFramePresented calls it, on
    /// the main thread at the end of a Core Graphics draw.
    final class FrameCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        private var last = 0.0

        func record() {
            let time = now()
            lock.lock()
            count += 1
            last = time
            lock.unlock()
        }

        var value: Int {
            lock.lock()
            defer { lock.unlock() }
            return count
        }

        /// When the last frame finished, on `now()`'s clock; 0 before any.
        var lastFrame: Double {
            lock.lock()
            defer { lock.unlock() }
            return last
        }
    }

    /// Keeps what the view sends to the program it hosts. In a replay nothing runs behind the
    /// view, so these are the terminal's answers to the recording's queries, and the check's.
    final class ReplyLog: @unchecked Sendable {
        private let lock = NSLock()
        private var bytes: [UInt8] = []
        private var total = 0

        func append(_ data: ArraySlice<UInt8>) {
            lock.lock()
            bytes.append(contentsOf: data)
            total += data.count
            lock.unlock()
        }

        func take() -> [UInt8] {
            lock.lock()
            defer {
                bytes.removeAll()
                lock.unlock()
            }
            return bytes
        }

        var totalBytes: Int {
            lock.lock()
            defer { lock.unlock() }
            return total
        }
    }

    enum MachineInfo {
        static func sysctlString(_ name: String) -> String? {
            var size = 0
            guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
            var buffer = [CChar](repeating: 0, count: size)
            guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
            return buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        }

        static func sysctlUInt64(_ name: String) -> UInt64? {
            var value: UInt64 = 0
            var size = MemoryLayout<UInt64>.size
            guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
            return value
        }

        static func current() -> HarnessResults.Machine {
            let version = ProcessInfo.processInfo.operatingSystemVersion
            var machine = HarnessResults.Machine()
            machine.model = sysctlString("hw.model") ?? "unknown"
            machine.chip = sysctlString("machdep.cpu.brand_string") ?? "unknown"
            machine.memoryBytes = sysctlUInt64("hw.memsize") ?? 0
            machine.macOSVersion = "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
            machine.macOSBuild = sysctlString("kern.osversion") ?? "unknown"
            machine.lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
            return machine
        }
    }

    enum Memory {
        /// The process's phys_footprint, what Activity Monitor calls Memory and jetsam
        /// counts, and its peak, from task_info(TASK_VM_INFO).
        static func footprint() -> (current: UInt64, peak: UInt64)? {
            var info = task_vm_info_data_t()
            var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
            let result = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
                }
            }
            guard result == KERN_SUCCESS else { return nil }
            return (info.phys_footprint, UInt64(max(0, info.ledger_phys_footprint_peak)))
        }
    }

    enum Build {
        static var configuration: String {
            #if DEBUG
                return "debug"
            #else
                return "release"
            #endif
        }
    }

    /// The window both runs draw in: titled, not resizable, sized to whole cells.
    @MainActor
    func makeWindow(for view: TerminalView, title: String) -> NSWindow {
        let size = view.getOptimalFrameSize().size
        view.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.center()
        window.makeKeyAndOrderFront(nil)
        // activate() is refused while another app is in front on some systems; the older
        // call still brings the harness forward (the frontend playbook, CC-12).
        NSApp.activate(ignoringOtherApps: true)
        window.makeFirstResponder(view)
        return window
    }

    /// The font both runs use: the system's monospaced face at 13 points.
    @MainActor
    func harnessFont() -> NSFont {
        NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
    }
#endif
