import AppKit
import Network
@testable import CCStudioModel

/// Outside a Worlds folder, the guard reads nothing: this file names what a world may not.
enum Effects {
    static func everything() throws {
        _ = URLSession.shared
        let process = Process()
        try process.run()
        NSWorkspace.shared.open(URL(fileURLWithPath: "/"))
        UserDefaults.standard.set(true, forKey: "world")
        _ = NSClassFromString("NSWorkspace")
    }
}
