import CCStudioModel
import SwiftUI

/// A world that keeps a choice of its own in the defaults, as a world may not: the Studio keeps
/// the world chosen, under AppDefaults' world key, outside every Worlds folder.
struct Choices: View {
    @AppStorage("office.zoom") private var zoom = 1.0 // expect: names AppStorage

    var body: some View {
        Text("Choices")
            .onAppear {
                UserDefaults.standard.set(zoom, forKey: AppDefaults.world) // expect: names UserDefaults | names AppDefaults
                _ = WorldStore(holding: .rooms) // expect: names WorldStore
                _ = AppearanceStore(holding: .dark) // expect: names AppearanceStore
            }
    }
}
