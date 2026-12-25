@testable import Model

// The test target imports Model with @testable, which lends Model's internal types to this
// target only, not to App.
let helper = Helper()
