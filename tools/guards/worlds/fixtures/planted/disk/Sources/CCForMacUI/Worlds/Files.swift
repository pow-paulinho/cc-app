import Foundation
import SwiftUI

/// A world that reads or writes a file, as a world may not: an export is the person's, in a save
/// panel the app opens.
struct Files: View {
    var body: some View {
        Text("Files")
            .fileExporter(isPresented: .constant(false), document: nil as Never?, contentType: .data) { _ in } // expect: names fileExporter
    }

    func touch(_ file: String) throws {
        _ = FileManager.default.contents(atPath: file) // expect: names FileManager
        let data = try Data(contentsOf: file) // expect: names contentsOf:
        try data.write(to: file) // expect: names write(to:)
        _ = try String(contentsOfFile: file) // expect: names contentsOfFile
        _ = Bundle.main.resourcePath // expect: names Bundle
        _ = open("/tmp/world", O_WRONLY) // expect: names open("…") | names O_WRONLY
        _ = NotificationLedgerFile.self // expect: names NotificationLedgerFile
        _ = BoardExporter.self // expect: names BoardExporter
    }
}
