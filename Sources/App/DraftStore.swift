import Foundation
import Observation

/// One locally kept, not-yet-saved edit.
struct StoredDraft: Codable, Equatable, Sendable {
    /// A post's uid, or `new-<UUID>` for a post that doesn't exist on Bear yet.
    var key: String
    var draft: PostDraft
    /// The post's `lastModified` when the edit started; used to spot changes made elsewhere meanwhile.
    var base: Date?
    var savedAt: Date

    var isNewPost: Bool { key.hasPrefix(DraftStore.newPrefix) }
}

/// Keeps unsaved edits on disk, one JSON file per draft, so they survive switching posts and quitting:
/// `~/Library/Application Support/Bear Blog/Drafts/<subdomain>/<key>.json`.
/// A file exists only while the edit differs from what Bear has; saving or discarding deletes it.
@MainActor
@Observable
final class DraftStore {
    nonisolated static let newPrefix = "new-"
    nonisolated static let maxAge: TimeInterval = 30 * 24 * 3600

    private(set) var items: [String: StoredDraft] = [:]
    private var directory: URL?
    /// Drafts thrown away for good. An editor still on screen must not write them back as it closes.
    private var discarded: Set<String> = []
    /// Edits that moved to the post's new uid as it was first saved. The next editor just continues them.
    private var continued: Set<String> = []
    /// Set while drafts can't be written to disk.
    private(set) var writeError: String?
    private let root: URL

    init(root: URL = DraftStore.defaultRoot) { self.root = root }

    nonisolated static var defaultRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Bear Blog/Drafts", isDirectory: true)
    }

    /// Loads the drafts of one blog (call on launch and after signing in).
    func open(subdomain: String) {
        let dir = root.appendingPathComponent(subdomain, isDirectory: true)
        directory = dir
        items = [:]
        discarded = []
        continued = []
        writeError = nil
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let decoder = Self.decoder
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file), let item = try? decoder.decode(StoredDraft.self, from: data) else { continue }
            if Date().timeIntervalSince(item.savedAt) > Self.maxAge {
                try? FileManager.default.removeItem(at: file)
            } else {
                items[item.key] = item
            }
        }
    }

    func close() {
        directory = nil
        items = [:]
    }

    func draft(for key: String) -> StoredDraft? { items[key] }

    /// Drafts of posts that aren't on Bear yet, newest first.
    var newPosts: [StoredDraft] {
        items.values.filter(\.isNewPost).sorted { $0.savedAt > $1.savedAt }
    }

    static func makeNewKey() -> String { newPrefix + UUID().uuidString }

    func save(key: String, draft: PostDraft, base: Date?) {
        guard let directory, !discarded.contains(key) else { return }
        let item = StoredDraft(key: key, draft: draft, base: base, savedAt: Date())
        items[key] = item
        do {
            try Self.encoder.encode(item).write(to: file(key, in: directory), options: .atomic)
            writeError = nil
        } catch {
            writeError = error.localizedDescription
        }
    }

    func markContinued(key: String) { continued.insert(key) }

    /// True once after `markContinued`.
    func takeContinued(key: String) -> Bool { continued.remove(key) != nil }

    func remove(key: String) {
        items[key] = nil
        guard let directory else { return }
        try? FileManager.default.removeItem(at: file(key, in: directory))
    }

    /// Removes a draft for good: later saves under this key are ignored.
    func discard(key: String) {
        discarded.insert(key)
        remove(key: key)
    }

    /// Folder holding this blog's draft files (nil when signed out).
    var folder: URL? { directory }

    /// Total size of the draft files, in bytes.
    var byteCount: Int {
        items.values.reduce(0) { $0 + ((try? Self.encoder.encode($1).count) ?? 0) }
    }

    /// Deletes every local draft of the current blog, including never-saved new posts.
    func clearAll() {
        for key in Array(items.keys) { remove(key: key) }
    }

    private func file(_ key: String, in directory: URL) -> URL {
        // Keys are uids or UUIDs, but never trust them in a path.
        let safe = key.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "_" }
        return directory.appendingPathComponent(String(safe) + ".json")
    }

    private static var encoder: JSONEncoder {
        let e = JSONEncoder()
        // Dates use the default (exact) number format: ISO 8601 drops fractions of a second, and then every
        // restored draft would look older than the post on Bear.
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }

    private static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            if let seconds = try? container.decode(Double.self) { return Date(timeIntervalSinceReferenceDate: seconds) }
            // Version 0.1.0 wrote ISO 8601 strings.
            if let date = BearDate.parse(try container.decode(String.self)) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unrecognised date")
        }
        return d
    }
}
