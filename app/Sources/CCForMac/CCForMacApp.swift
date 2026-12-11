import AppKit
import CCCoreLink
import CCDesign
import os
import SwiftUI

/// The app's own log, in the unified log under the subsystem com.commitcycle.mac.
@MainActor private let log = Logger(subsystem: "com.commitcycle.mac", category: "lifecycle")

/// SIGTERM's handler, which does nothing: the app quits from a dispatch source instead.
private func catchTermination(_: Int32) {}

/// CC for Mac: a menu bar item backed by the core.
///
/// This skeleton starts the core, asks it who it is, and shows the answer. Quitting
/// closes the core's input and waits for it to exit before the app goes.
@main
struct CCForMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            CoreMenu(core: appDelegate.core)
        } label: {
            CoreLabel(core: appDelegate.core)
        }
    }
}

/// The menu bar item: "CC", and the core's version while a core that has answered runs.
struct CoreLabel: View {
    @ObservedObject var core: CoreModel

    var body: some View {
        Text(core.version.map { "CC \($0)" } ?? "CC")
    }
}

struct CoreMenu: View {
    @ObservedObject var core: CoreModel

    var body: some View {
        Text(core.status)
        Divider()
        Button("Quit CC") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let core = CoreModel()
    private var terminationSignal: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The bundle's Info.plist sets LSUIElement. Run with `swift run`, there is no
        // bundle, so say it here too: a menu bar item, no Dock icon.
        NSApp.setActivationPolicy(.accessory)

        log.notice("launched")
        registerFonts()
        core.start()

        // SIGTERM quits the way the menu does, so the core is stopped before the app goes.
        // The signal is caught by a handler that does nothing, not ignored: exec resets a
        // caught signal to its default but keeps an ignored one ignored, so every core the
        // app starts, now or later, can still be ended by SIGTERM. The dispatch source
        // below sees the signal either way.
        signal(SIGTERM, catchTermination)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler {
            MainActor.assumeIsolated {
                log.notice("SIGTERM received: quitting")
                // From the run loop, not from inside this dispatch block: terminating
                // inside a block on the main queue can stall anything else queued there.
                // In the common modes, so it runs while the menu is open too.
                NSApp.perform(
                    #selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0, inModes: [.common])
            }
        }
        source.resume()
        terminationSignal = source
    }

    /// Registers the fonts make-app.sh bundles, at launch, and says whether every face
    /// resolves, which CI checks in the app's log. Run with `swift run`, outside a bundle,
    /// there are none, and text falls back to the system's font.
    private func registerFonts() {
        Task {
            let fonts = await CCFontRegistry.registerBundledFonts()
            let resolved = fonts.resolved.map(\.postScriptName).joined(separator: ", ")
            if fonts.isComplete {
                log.notice("fonts: registered \(resolved, privacy: .public)")
            } else {
                let missing = fonts.missing.map(\.postScriptName).joined(separator: ", ")
                let errors = fonts.errors.joined(separator: "; ")
                log.error("fonts: missing \(missing, privacy: .public): \(errors, privacy: .public)")
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // The last thing the app does. Nothing async runs after this, so the core is
        // stopped here, synchronously.
        core.stopBeforeExit()
    }
}

@MainActor
final class CoreModel: ObservableObject {
    @Published private(set) var status = "Starting the core…"
    /// The core's version, from its answer to hello, for as long as it runs.
    @Published private(set) var version: String?

    private var process: CoreProcess?
    private var stopping = false
    /// Set by the exit task as soon as it hears the core has gone.
    private var coreHasExited = false

    func start() {
        guard process == nil else { return }
        guard let executable = Self.coreExecutable() else {
            status = "The core is missing from this build"
            log.error("no core to start")
            return
        }
        let process = CoreProcess(executable: executable)
        do {
            try process.start()
        } catch {
            status = "The core did not start"
            log.error("the core did not start: \(String(describing: error), privacy: .public)")
            return
        }
        // Kept only once it runs, so that quitting never reports on a core that never started.
        self.process = process
        log.notice("core started, pid \(process.processIdentifier, privacy: .public)")
        // Both tasks run on the main actor, and the exit task marks the core gone before
        // anything else: so whichever of them runs last, a core that has gone is shown
        // as stopped, whatever CoreProcess reports by then.
        Task {
            do {
                // Generous: a first launch can be slow while the system checks the core.
                let hello = try await process.hello(timeout: .seconds(15))
                log.notice("core answered: \(hello.name, privacy: .public) \(hello.version, privacy: .public), protocol \(hello.protocol, privacy: .public)")
                guard !coreHasExited else { return }
                version = hello.version
                if hello.protocol == appProtocolVersion {
                    status = "\(hello.name) \(hello.version)"
                } else {
                    status = "\(hello.name) \(hello.version) speaks protocol \(hello.protocol), this app \(appProtocolVersion)"
                }
            } catch {
                guard !stopping else { return }
                log.error("the core did not answer: \(String(describing: error), privacy: .public)")
                guard !coreHasExited else { return }
                status = "The core did not answer"
            }
        }
        Task {
            let exitStatus = await process.exited()
            coreHasExited = true
            guard !stopping else { return }
            version = nil
            status = "The core stopped (status \(exitStatus))"
            log.error("the core stopped while the app runs, status \(exitStatus, privacy: .public)")
        }
    }

    /// Closes the core's input and waits up to a second for it to exit; past that, ends it.
    func stopBeforeExit() {
        stopping = true
        guard let process else { return }
        if process.stopAndWait(timeout: .seconds(1)) {
            // Foundation can report the exit a moment before the status is set: wait a
            // little for it, so the line says how the core ended.
            let deadline = ContinuousClock.now + .milliseconds(100)
            while process.terminationStatus == nil, ContinuousClock.now < deadline {
                Thread.sleep(forTimeInterval: 0.001)
            }
            let exitStatus = process.terminationStatus.map { "\($0)" } ?? "not reported yet"
            log.notice("core stopped before the app exits, status \(exitStatus, privacy: .public)")
        } else {
            log.notice("core still running a second after the app stopped it: ended with SIGKILL")
        }
    }

    /// The core inside the app bundle. Run from `swift run`, there is no bundle, so
    /// CC_CORE_BIN names the core instead; a bundled app never reads it.
    static func coreExecutable() -> URL? {
        if Bundle.main.bundleURL.pathExtension == "app" {
            return Bundle.main.url(forAuxiliaryExecutable: "cc-core")
        }
        guard let path = ProcessInfo.processInfo.environment["CC_CORE_BIN"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path)
    }
}
