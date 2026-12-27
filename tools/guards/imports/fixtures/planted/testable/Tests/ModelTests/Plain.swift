import Model

// A plain import does not see an internal type.
let model = Model()
let helper = Helper() // expect: Helper @testable import Model
