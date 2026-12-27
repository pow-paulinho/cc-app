import Foundation
import SwiftUI

/// A world that finds code by name, past every name the guard reads, as a world may not.
struct ByName {
    func reach() {
        _ = NSClassFromString("NSWorkspace") // expect: names NSClassFromString | names NSWorkspace
        NSObject().perform(#selector(NSObject.copy)) // expect: names perform(_:) | names #selector
        _ = dlsym(nil, "system") // expect: names dlsym
        _ = NSObject().value(forKey: "title") // expect: names value(forKey:)
        _ = objc_getClass("NSApplication") // expect: names objc_getClass | names NSApplication
        _ = Darwin.getpid() // expect: names Darwin
    }
}

@_silgen_name("system") // expect: names _silgen_name
func run(_ command: UnsafePointer<CChar>) -> Int32
