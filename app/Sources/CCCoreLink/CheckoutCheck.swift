import CCSessions
import Foundation

// A board's checkout on this Mac as a method (CC-57), as core/PROTOCOL.md describes it under
// "A board's checkout on this Mac". The data is CCSessions', which links no core.

/// `checkout.check` answers whether a folder is the top folder of a checkout whose
/// `.zones/board.json` names the board. The board is asked nothing, so it needs no key.
extension CheckoutCheck: CoreMethod {
    public static let name = "checkout.check"
}

extension CoreCalling {
    /// Whether `path` is the top folder of a checkout of `board` on this Mac. Local to the Mac:
    /// git and the board's file answer, within 5 seconds, so it costs no board's budget.
    public func checkoutCheck(_ board: String, path: String, timeout: Duration = .seconds(10)) async throws -> CheckoutCheck.Result {
        try await call(CheckoutCheck.self, CheckoutCheck.Params(board: board, path: path), timeout: timeout)
    }
}
