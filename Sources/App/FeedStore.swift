import Foundation
import Observation

struct Subscription: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var feedURL: URL
    var siteURL: URL?
}

struct ReaderEntry: Codable, Identifiable, Hashable {
    var id: String // "<feed id>|<entry id>"
    var feedID: UUID
    var feedTitle: String
    var entry: FeedEntry
    var fetchedAt: Date

    /// Feeds without dates sort by when we first saw the entry.
    var date: Date { entry.published ?? fetchedAt }
}

enum FeedStoreError: LocalizedError {
    case alreadySubscribed

    var errorDescription: String? {
        switch self {
        case .alreadySubscribed: return "You're already subscribed to that feed."
        }
    }
}

/// Subscriptions, cached entries and read state for the Read tab. Saved as JSON in Application Support.
@MainActor
@Observable
final class FeedStore {
    private(set) var subscriptions: [Subscription] = []
    private(set) var entries: [ReaderEntry] = []
    private(set) var readIDs: Set<String> = []
    private(set) var isRefreshing = false
    var refreshError: String?
    /// Set when the saved feeds couldn't be read at launch.
    var loadError: String?

    private let client: FeedClient
    private let fileURL: URL
    private var hasRefreshedThisLaunch = false
    private var canSave = true
    /// Feeds of blogs that signed in here. Each is added once, so unsubscribing from it lasts.
    private var ownFeeds: Set<URL> = []

    private struct Snapshot: Codable {
        var subscriptions: [Subscription]
        var entries: [ReaderEntry]
        var readIDs: [String]
        var ownFeeds: [URL]?
    }

    init(directory: URL = FeedStore.defaultDirectory, client: FeedClient = FeedClient()) {
        self.client = client
        fileURL = directory.appendingPathComponent("BearBlogMac/reader.json")
        load()
    }

    nonisolated static var defaultDirectory: URL {
        #if DEBUG
        // Lets screenshots run against an empty or seeded store instead of the real one.
        if let dir = ProcessInfo.processInfo.environment["BEARBLOG_DATA_DIR"] { return URL(fileURLWithPath: dir) }
        #endif
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    // MARK: Reading

    var timeline: [ReaderEntry] {
        entries.sorted { $0.date > $1.date }
    }

    func isRead(_ entry: ReaderEntry) -> Bool { readIDs.contains(entry.id) }

    func unreadCount(for feedID: UUID? = nil) -> Int {
        entries.filter { (feedID == nil || $0.feedID == feedID) && !readIDs.contains($0.id) }.count
    }

    func markRead(_ entry: ReaderEntry) {
        guard readIDs.insert(entry.id).inserted else { return }
        save()
    }

    func markUnread(_ entry: ReaderEntry) {
        guard readIDs.remove(entry.id) != nil else { return }
        save()
    }

    func clearReadHistory() {
        readIDs.removeAll()
        save()
    }

    func markAllRead(feedID: UUID? = nil) {
        for entry in entries where feedID == nil || entry.feedID == feedID {
            readIDs.insert(entry.id)
        }
        save()
    }

    // MARK: Subscriptions

    /// Accepts a feed URL or a blog address; finds the feed and subscribes.
    func add(_ input: String) async throws {
        let (url, feed) = try await client.discover(input)
        try subscribe(feedURL: url, feed: feed)
    }

    /// Subscribes to the signed-in blog's own feed the first time, so "view posts" works out of the box.
    func ensureSubscribed(to url: URL, title: String) async {
        guard ownFeeds.insert(url).inserted else { return }
        guard !isSubscribed(to: url) else { return save() }
        if let feed = try? await client.load(url) {
            try? subscribe(feedURL: url, feed: feed)
        } else {
            subscriptions.append(Subscription(title: title, feedURL: url, siteURL: nil))
            save()
        }
    }

    func entries(for feedID: UUID?) -> [ReaderEntry] {
        timeline.filter { feedID == nil || $0.feedID == feedID }
    }

    func reload(_ subscription: Subscription) async {
        if let feed = try? await client.load(subscription.feedURL) {
            merge(feed, into: subscription)
            save()
        }
    }

    func isSubscribed(to feedURL: URL) -> Bool {
        subscriptions.contains { $0.feedURL == feedURL }
    }

    /// For aggregated feeds like Bear's Discover, the entry's own blog is more useful than the feed's name.
    func sourceLabel(for entry: ReaderEntry) -> String {
        let feedHost = subscriptions.first { $0.id == entry.feedID }?.siteURL?.host
        if let host = entry.entry.link?.host, host != feedHost { return host }
        return entry.feedTitle
    }

    func subscribe(feedURL url: URL, feed: ParsedFeed) throws {
        guard !subscriptions.contains(where: { $0.feedURL == url }) else {
            throw FeedStoreError.alreadySubscribed
        }
        let subscription = Subscription(
            title: feed.title.isEmpty ? (url.host ?? url.absoluteString) : feed.title,
            feedURL: url,
            siteURL: feed.siteURL
        )
        subscriptions.append(subscription)
        merge(feed, into: subscription)
        save()
    }

    func remove(_ subscription: Subscription) {
        subscriptions.removeAll { $0.id == subscription.id }
        entries.removeAll { $0.feedID == subscription.id }
        readIDs = readIDs.filter { !$0.hasPrefix("\(subscription.id.uuidString)|") }
        save()
    }

    // MARK: Refreshing

    func refreshIfNeeded() async {
        guard !hasRefreshedThisLaunch else { return }
        await refreshAll()
    }

    func refreshAll() async {
        guard !isRefreshing, !subscriptions.isEmpty else { return }
        isRefreshing = true
        hasRefreshedThisLaunch = true
        defer { isRefreshing = false }

        let client = self.client
        let subscriptions = self.subscriptions
        var failed: [String] = []

        await withTaskGroup(of: (Subscription, ParsedFeed?).self) { group in
            for subscription in subscriptions {
                group.addTask {
                    let feed = try? await client.load(subscription.feedURL)
                    return (subscription, feed)
                }
            }
            for await (subscription, feed) in group {
                if let feed {
                    merge(feed, into: subscription)
                } else {
                    failed.append(subscription.title)
                }
            }
        }

        if Task.isCancelled {
            hasRefreshedThisLaunch = false // signing in to another blog stops a refresh; the next one starts over
            save()
            return
        }
        refreshError = failed.isEmpty ? nil : "Couldn't refresh: " + failed.joined(separator: ", ")
        save()
    }

    // MARK: Internals

    private func merge(_ feed: ParsedFeed, into subscription: Subscription) {
        // It may have been removed while its reply was on the way. An empty feed is more likely broken than cleared.
        guard subscriptions.contains(where: { $0.id == subscription.id }), !feed.entries.isEmpty else { return }
        let previous = Dictionary(
            entries.filter { $0.feedID == subscription.id }.map { ($0.id, $0.fetchedAt) },
            uniquingKeysWith: { first, _ in first }
        )

        var seen = Set<String>()
        var fresh: [ReaderEntry] = []
        for entry in feed.entries.prefix(100) {
            let id = "\(subscription.id.uuidString)|\(entry.id)"
            guard seen.insert(id).inserted else { continue }
            fresh.append(
                ReaderEntry(
                    id: id,
                    feedID: subscription.id,
                    feedTitle: subscription.title,
                    entry: entry,
                    fetchedAt: previous[id] ?? Date()
                ))
        }
        entries.removeAll { $0.feedID == subscription.id }
        entries += fresh
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            let snapshot = try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: fileURL))
            subscriptions = snapshot.subscriptions
            let feedIDs = Set(subscriptions.map(\.id))
            entries = snapshot.entries.filter { feedIDs.contains($0.feedID) }.map { item in
                var item = item
                if item.entry.link?.isWebPage == false { item.entry.link = nil } // saved before the parser checked links
                return item
            }
            readIDs = Set(snapshot.readIDs)
            ownFeeds = Set(snapshot.ownFeeds ?? [])
        } catch {
            setDamagedFileAside()
        }
    }

    /// Keeps a file we can't read: the next save would otherwise replace every subscription with an empty list.
    private func setDamagedFileAside() {
        let copy = fileURL.deletingLastPathComponent().appendingPathComponent("reader-damaged-\(Int(Date().timeIntervalSince1970)).json")
        do {
            try FileManager.default.moveItem(at: fileURL, to: copy)
            loadError = "Your feeds couldn't be read, so the list starts empty. The old file is kept at \(copy.path)"
        } catch {
            canSave = false
            loadError = "Your feeds couldn't be read. Changes to feeds won't be saved. The file is at \(fileURL.path)"
        }
    }

    private func save() {
        guard canSave else { return }
        let snapshot = Snapshot(subscriptions: subscriptions, entries: entries, readIDs: Array(readIDs), ownFeeds: Array(ownFeeds))
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}
