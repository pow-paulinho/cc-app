import Foundation
import SwiftUI

/// A world that fetches what it shows, as a world may not: the core reads the boards.
struct Fetch: View {
    let address = URL(string: "https://example.com") // expect: names URL
    var body: some View {
        AsyncImage(url: address) // expect: names AsyncImage
    }

    func load() async throws {
        let request = URLRequest(url: address!) // expect: names URLRequest
        _ = try await URLSession.shared.data(for: request) // expect: names URLSession
        _ = NWConnection.self // expect: names NWConnection
        _ = socket(2, 1, 0) // expect: names socket(_:_:_:)
        let stream: InputStream? = nil // expect: names InputStream
        _ = stream
    }
}
