import CCCoreLink
import CCStudioModel
import Foundation

/// What the app tells the core, and the menu, of the keys a store holds.
public enum PairedBoards {
    /// Every board's key in use, with its address, for boards.set: at launch and after each
    /// restart of the core. A key the store cannot read is left out, and named in `skipped`.
    public static func credentials(in store: any KeyStore, skipped: (@Sendable (KeyEntry, any Error) -> Void)? = nil)
        -> [BoardCredential]
    {
        let entries = (try? store.entries()) ?? []
        return entries.filter { $0.generation == 0 }.sorted { $0.board < $1.board }.compactMap { entry in
            do {
                let key = try store.value(of: entry)
                return BoardCredential(tenant: entry.board.tenant, repo: entry.board.repo, base: entry.base, key: key)
            } catch {
                skipped?(entry, error)
                return nil
            }
        }
    }

    /// Every board this Mac holds a key for, in use or older, in order: what the menu lists.
    public static func boards(in store: any KeyStore) -> [BoardName] {
        Array(Set(((try? store.entries()) ?? []).map(\.board))).sorted()
    }
}
