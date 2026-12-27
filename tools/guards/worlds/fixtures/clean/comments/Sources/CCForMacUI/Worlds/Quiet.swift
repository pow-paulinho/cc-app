import SwiftUI

// A world names what it may not only where the guard reads nothing: in comments. URLSession,
// Process, SecItemCopyMatching, FileManager, UserDefaults, NSWorkspace, NSPasteboard,
// NotificationCenter, CoreSupervisor, StudioActions, ProposedWrite, NSClassFromString.

/// Doc comments too: `Link(destination:)` and `openURL` stay in the comment.
/* Block comments, /* nested ones */ and all: fork(), system("ls"), perform(#selector(x)). */
struct Quiet: View {
    var body: some View {
        Text("A quiet world") // AppStorage, KeyStore, Data(contentsOf: file)
    }
}
