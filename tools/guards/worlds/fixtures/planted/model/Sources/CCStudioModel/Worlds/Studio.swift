import Foundation

// What the Studio does for a world lives outside every Worlds folder: the mapping of an intent
// to the Studio's action, beside StudioActions, and the world chosen, in the defaults. Here,
// each is what a world may not name.

extension WorldIntent {
    var action: StudioAction { // expect: names StudioAction
        switch self {
        case .open(let place): .open(place)
        case .show(let world): .showWorld(world)
        }
    }
}

final class Store {
    let defaults = UserDefaults.standard // expect: names UserDefaults
    var world: String? { defaults.string(forKey: AppDefaults.world) } // expect: names AppDefaults
}
