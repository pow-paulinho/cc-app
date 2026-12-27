/// How long a test waits for a condition before it fails (CC-58). It bounds the wait and never
/// fills it: a test goes on as soon as its condition holds, so the bound costs nothing on an idle
/// machine, and a runner busy with other builds still gets there. A fixed wait that checks that
/// nothing happens is not one of these: it keeps its own time, and says so where it waits. Nor is
/// a look that fails nothing, as the half second a window is given to become key before the older
/// call insists: it keeps its time, and the wait after it is the one that fails.
let waitLimit: Duration = .seconds(30)
