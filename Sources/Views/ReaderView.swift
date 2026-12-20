import AppKit
import SwiftUI

/// How the article column shows a post.
enum ArticleMode: String, CaseIterable {
    /// The feed's HTML in the app's own clean style.
    case reader
    /// The post's real page, with its blog's theme (JavaScript stays off).
    case original
}

/// The entry list for one feed (or all of them).
struct FeedEntryColumn: View {
    let feedID: UUID?

    @Environment(AppModel.self) private var model
    @Environment(FeedStore.self) private var feeds
    @AppStorage(Prefs.markReadOnOpen) private var markReadOnOpen = true
    @State private var showingAdd = false

    private var title: String {
        guard let feedID else { return "All Feeds" }
        return feeds.subscriptions.first { $0.id == feedID }?.title ?? "Feed"
    }

    private var entries: [ReaderEntry] {
        feeds.entries(for: feedID).filter { entry in
            (!model.unreadOnly || !feeds.isRead(entry) || entry.id == model.entrySelection)
                && (model.readerSearch.isEmpty || entry.entry.title.localizedCaseInsensitiveContains(model.readerSearch))
        }
    }

    var body: some View {
        @Bindable var model = model
        List(selection: $model.entrySelection) {
            ForEach(entries) { entry in
                EntryRow(entry: entry, source: feedID == nil ? feeds.sourceLabel(for: entry) : nil, isRead: feeds.isRead(entry))
                    .tag(entry.id)
                    .contextMenu {
                        if let link = entry.entry.link {
                            Button("Open in Browser") { LinkPolicy.open(link) }
                            Button("Copy Link") { copy(link.absoluteString) }
                        }
                        Button(feeds.isRead(entry) ? "Mark as Unread" : "Mark as Read") {
                            feeds.isRead(entry) ? feeds.markUnread(entry) : feeds.markRead(entry)
                        }
                    }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                FilterField(text: $model.readerSearch, prompt: "Filter titles")
                if let error = feeds.loadError { ErrorBanner(message: error) { feeds.loadError = nil } }
                if let error = feeds.refreshError { ErrorBanner(message: error) { feeds.refreshError = nil } }
            }
        }
        .overlay {
            if feeds.subscriptions.isEmpty {
                ContentUnavailableView {
                    Label("No feeds", systemImage: "dot.radiowaves.up.forward")
                } description: {
                    Text("Add any RSS or Atom feed, or just a blog's address.")
                } actions: {
                    Button("Add Feed…") { showingAdd = true }
                }
            } else if entries.isEmpty {
                ContentUnavailableView(
                    feeds.isRefreshing ? "Loading…" : (model.unreadOnly ? "All caught up" : "Nothing here"),
                    systemImage: "tray")
            }
        }
        .navigationTitle(title)
        .navigationSubtitle("\(feeds.unreadCount(for: feedID)) unread")
        .toolbar {
            ToolbarItemGroup {
                Toggle(isOn: $model.unreadOnly) {
                    Label(
                        "Unread Only",
                        systemImage: model.unreadOnly ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
                .help(model.unreadOnly ? "Showing unread only. Click to show everything" : "Show unread only")
                Button {
                    feeds.markAllRead(feedID: feedID)
                } label: {
                    Label("Mark All Read", systemImage: "checkmark.circle")
                }
                .keyboardShortcut("k", modifiers: [.command, .shift])
                .help("Mark all as read (⇧⌘K)")
                Button {
                    Task { await feeds.refreshAll() }
                } label: {
                    if feeds.isRefreshing { ProgressView().controlSize(.small) } else { Label("Refresh", systemImage: "arrow.clockwise") }
                }
                .keyboardShortcut("r")
                .disabled(feeds.isRefreshing)
                .help("Refresh all feeds (⌘R)")
            }
        }
        .sheet(isPresented: $showingAdd) { AddFeedSheet() }
        .onChange(of: model.entrySelection) {
            if markReadOnOpen, let id = model.entrySelection, let entry = feeds.entries.first(where: { $0.id == id }) {
                feeds.markRead(entry)
            }
        }
    }
}

/// The selected article, either in reader style or as the original page.
struct ArticleColumn: View {
    @Environment(AppModel.self) private var model
    @Environment(FeedStore.self) private var feeds
    @AppStorage(Prefs.articleMode) private var mode: ArticleMode = .reader
    @AppStorage(Prefs.readerFontSize) private var fontSize: Double = 16

    private var entry: ReaderEntry? {
        guard let id = model.entrySelection else { return nil }
        return feeds.entries.first { $0.id == id }
    }

    var body: some View {
        Group {
            if let entry {
                if mode == .original, let link = entry.entry.link {
                    HTMLView(url: link).id(link)
                } else {
                    HTMLView(html: html(for: entry), baseURL: entry.entry.link)
                }
            } else {
                ContentUnavailableView("No article selected", systemImage: "newspaper")
            }
        }
        .navigationTitle("")
        .toolbar {
            ToolbarItemGroup {
                Picker("View", selection: $mode) {
                    Label("Reader", systemImage: "text.alignleft").tag(ArticleMode.reader)
                        .help("Reader: the feed's text in a clean, consistent style")
                    Label("Original", systemImage: "paintpalette").tag(ArticleMode.original)
                        .help("Original: the post's own page, with its blog's theme")
                }
                .pickerStyle(.segmented)
                .labelStyle(.iconOnly)
                .fixedSize()
                .disabled(entry?.entry.link == nil)
                .help(
                    mode == .reader
                        ? "Reader view. Switch to Original to see the blog's own theme"
                        : "Original page with the blog's theme. Switch to Reader for a clean view")

                if let link = entry?.entry.link {
                    Button {
                        copy(link.absoluteString)
                    } label: {
                        Label("Copy Link", systemImage: "link")
                    }
                    .help("Copy the article's link")
                    if let shareURL = entry?.entry.shareURL {
                        ShareLink(item: shareURL) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                        .help("Share the article's link")
                    }
                    Button {
                        LinkPolicy.open(link)
                    } label: {
                        Label("Open in Browser", systemImage: "safari")
                    }
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("Open in your browser (⌘↩)")
                }
            }
        }
    }

    private func html(for entry: ReaderEntry) -> String {
        var meta = [feeds.sourceLabel(for: entry)]
        if let author = entry.entry.author { meta.append(author) }
        if let date = entry.entry.published { meta.append(date.formatted(date: .long, time: .omitted)) }
        let body = entry.entry.contentHTML ?? entry.entry.summary ?? ""
        var footer = ""
        if let link = entry.entry.link {
            footer = "<hr><p class=\"meta\"><a href=\"\(link.absoluteString.htmlEscaped)\">Read on the web →</a></p>"
        }
        return PreviewDocument.wrap(title: entry.entry.title, meta: meta.joined(separator: " · "), body: body + footer, fontSize: fontSize)
    }
}

struct EntryRow: View {
    let entry: ReaderEntry
    let source: String?
    let isRead: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(isRead ? Color.clear : Color.accentColor)
                .frame(width: 7, height: 7)
                .padding(.top, 6)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.entry.title.isEmpty ? "Untitled" : entry.entry.title)
                    .font(.headline)
                    .foregroundStyle(isRead ? .secondary : .primary)
                    .lineLimit(2)
                if let snippet = (entry.entry.summary ?? entry.entry.contentHTML)?.strippingHTML, !snippet.isEmpty {
                    Text(snippet).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                }
                HStack(spacing: 6) {
                    if let source { Text(source).lineLimit(1) }
                    Text(entry.date, format: .relative(presentation: .named))
                }
                .font(.caption)
                .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
        .accessibilityValue(isRead ? "" : "Unread")
    }
}

struct AddFeedSheet: View {
    @Environment(FeedStore.self) private var feeds
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @State private var working = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add a feed").font(.title3.bold())
            Text("Paste an RSS or Atom feed URL, or just a blog address like someone.bearblog.dev.")
                .foregroundStyle(.secondary)
            TextField("Feed or website", text: $input, prompt: Text(verbatim: "someone.bearblog.dev or https://example.com/feed/"))
                .textFieldStyle(.roundedBorder)
                .onSubmit { Task { await add() } }
            if let error { Text(error).foregroundStyle(.red).font(.callout) }
            HStack {
                Button("Bear Discover") { input = "https://bearblog.dev/discover/feed/" }
                    .buttonStyle(.link)
                    .help("Fill in Bear's Discover feed")
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button {
                    Task { await add() }
                } label: {
                    if working { ProgressView().controlSize(.small) } else { Text("Add") }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(input.isEmpty || working)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    private func add() async {
        working = true
        error = nil
        defer { working = false }
        do {
            try await feeds.add(input)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
