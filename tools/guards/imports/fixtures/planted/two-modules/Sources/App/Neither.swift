import Foundation

let shared: Shared? = nil // expect: Shared import Alpha or import Beta
let beta: OnlyBeta? = nil // expect: OnlyBeta import Beta
