import Testing

/// How long a test waits for a condition before it fails (CC-58). It bounds the wait and never
/// fills it: a test goes on as soon as its condition holds, so the bound costs nothing on an idle
/// machine, and a runner busy with other builds still gets there. A fixed wait that checks that
/// nothing happens is not one of these: it keeps its own time, and says so where it waits.
let waitLimit: Duration = .seconds(30)

/// Lets the work under test run until `condition` holds, for at most `limit`, on the caller's
/// actor: the condition reads what that work changes there.
func until(
    within limit: Duration = waitLimit, isolation: isolated (any Actor)? = #isolation,
    sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool
) async throws {
    let deadline = ContinuousClock.now + limit
    while !condition() {
        try #require(ContinuousClock.now < deadline, "never got there", sourceLocation: sourceLocation)
        await Task.yield()
        try await Task.sleep(for: .milliseconds(5))
    }
}
