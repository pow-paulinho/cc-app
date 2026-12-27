import Foundation

/// A name in a string counts, as one handed to a lookup by name would: comments go, strings stay.
enum Words {
    static let process = "Process" // expect: names Process
    static let raw = #"UserDefaults"# // expect: names UserDefaults
    static let interpolated = "\(URLSession.shared)" // expect: names URLSession
    static let lines = """
        Keychain
        """ // expect -1: names Keychain
    static let fine = "Rooms, one board at a time" // Process, in the comment, is not read
}
