import Foundation

// A board's checkout on this Mac, as core/PROTOCOL.md describes it under "A board's checkout on
// this Mac" (CC-57): the data only, with no core. CCCoreLink asks the core for it
// (`checkout.check`); the Studio's model words the answer, and the app keeps a checkout the
// core accepted in its defaults.

/// Whether a folder the person chose is the top folder of a git checkout whose
/// `.zones/board.json` names a board. The core reads it as it reads a session's folder, so a
/// checkout it accepts is one whose sessions it binds to that board. CCCoreLink makes this the
/// `checkout.check` method.
public enum CheckoutCheck: Sendable {
    /// The folder, and the board it should be a checkout of.
    public struct Params: Codable, Sendable, Equatable {
        /// `tenant/repo`.
        public var board: String
        /// The folder the person chose: an absolute path, on one line.
        public var path: String

        public init(board: String, path: String) {
            self.board = board
            self.path = path
        }
    }

    /// What the core found: the checkout, why it is not one, or why it could not say.
    public struct Result: Codable, Sendable, Equatable {
        public var board: String
        public var path: String
        public var status: Status
        /// With `ok`: the checkout's top folder as git names it, every link on the way resolved.
        public var checkout: String?
        /// With `refused`: why.
        public var reason: Refusal?
        /// With `notTopLevel`: the top folder of the checkout the folder is inside.
        public var top: String?
        /// With `otherBoard`: the board the checkout's `.zones/board.json` names.
        public var names: String?
        /// With `failed`: why, fit to show a person.
        public var message: String?

        public init(
            board: String, path: String, status: Status, checkout: String? = nil, reason: Refusal? = nil, top: String? = nil,
            names: String? = nil, message: String? = nil
        ) {
            self.board = board
            self.path = path
            self.status = status
            self.checkout = checkout
            self.reason = reason
            self.top = top
            self.names = names
            self.message = message
        }
    }

    public enum Status: String, Codable, Sendable, CaseIterable {
        case ok, refused, failed
    }

    /// Why a folder is not a board's checkout.
    public enum Refusal: String, Codable, Sendable, CaseIterable {
        /// Nothing is there, or it is not a folder.
        case notAFolder = "not_a_folder"
        /// git finds no checkout there.
        case notACheckout = "not_a_checkout"
        /// The folder is inside a checkout, not its top folder.
        case notTopLevel = "not_top_level"
        /// The checkout has no `.zones/board.json` the core reads.
        case noBoard = "no_board"
        /// Its `.zones/board.json` names another board.
        case otherBoard = "other_board"
    }
}
