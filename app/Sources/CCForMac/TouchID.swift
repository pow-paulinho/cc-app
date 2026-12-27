import CCStudioModel
import Foundation
import LocalAuthentication

/// Touch ID, or the Mac's password, before a decision leaves the Mac (CC-29): the
/// confirmation asks it once for each decision, and sends nothing unless it passed. The
/// reason names the action and the board, as macOS shows it under the app's name: 'CC for
/// Mac is trying to approve access request REQ-7 on pow/cc-app.' It is a lock on this Mac
/// only: the board never sees it.
struct TouchIDAuthenticator: WriteAuthenticating {
    func authenticate(reason: String) async -> WriteAuthentication {
        // A context for each decision: nothing one passed carries over to the next.
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            return .failed(error?.localizedDescription ?? "This Mac cannot ask for Touch ID or its password.")
        }
        do {
            let passed = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            return passed ? .passed : .failed("Touch ID did not say yes.")
        } catch let error as LAError {
            switch error.code {
            case .userCancel, .appCancel, .systemCancel:
                return .cancelled
            default:
                return .failed(error.localizedDescription)
            }
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}
