import AppKit
import CCCoreLink
import SwiftUI

/// CC for Mac: a menu bar item backed by the core.
///
/// This skeleton starts the core, asks it who it is, and shows the answer. Quitting
/// closes the core's input, waits for it to exit, and only then lets the app go.
@main
struct CCForMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            CoreMenu(core: appDelegate.core)
        } label: {
            Text("CC")
        }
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

        // SIGTERM quits the way the menu does, so the core is stopped before the app goes.
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler {
            MainActor.assumeIsolated { NSApplication.shared.terminate(nil) }
        }
        source.resume()
        terminationSignal = source

        core.start()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await core.stop()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

@MainActor
final class CoreModel: ObservableObject {
    @Published private(set) var status = "Starting the core…"

    private var process: CoreProcess?
    private var stopping = false

    func start() {
        guard process == nil else { return }
        guard let executable = Self.coreExecutable() else {
            status = "The core is missing from this build"
            return
        }
        let process = CoreProcess(executable: executable)
        self.process = process
        do {
            try process.start()
        } catch {
            status = "The core did not start"
            return
        }
        Task {
            do {
                // Generous: a first launch can be slow while the system checks the core.
                let hello = try await process.hello(timeout: .seconds(15))
                if hello.protocol == appProtocolVersion {
                    status = "\(hello.name) \(hello.version)"
                } else {
                    status = "\(hello.name) \(hello.version) speaks protocol \(hello.protocol), this app \(appProtocolVersion)"
                }
            } catch {
                if !stopping { status = "The core did not answer" }
            }
        }
        Task {
            let exitStatus = await process.exited()
            if !stopping { status = "The core stopped (status \(exitStatus))" }
        }
    }

    /// Closes the core's input and waits up to a second for it to exit; past that, ends it.
    func stop() async {
        guard let process else { return }
        stopping = true
        process.stop()
        if await process.waitForExit(timeout: .seconds(1)) { return }
        process.terminate()
        _ = await process.waitForExit(timeout: .seconds(1))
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
