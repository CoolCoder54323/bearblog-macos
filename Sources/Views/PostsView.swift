import SwiftUI

struct PostListColumn: View {
    let client: BearClient
    let status: PostStatus?
    let isPage: Bool

    @Environment(AppModel.self) private var model
    @State private var pendingDelete: Post?
    @State private var pendingDiscard: String?

    private var store: PostListStore { model.posts }

    private var title: String {
        if isPage { return "Pages" }
        switch status {
        case .draft: return "Drafts"
        case .published: return "Published"
        case .scheduled: return "Scheduled"
        case nil: return "All Posts"
        }
    }

    private var filtered: [Post] {
        guard !store.search.isEmpty else { return store.posts }
        return store.posts.filter {
            $0.title.localizedCaseInsensitiveContains(store.search)
                || ($0.tags ?? []).contains { $0.localizedCaseInsensitiveContains(store.search) }
        }
    }

    /// Posts that exist only on this Mac, shown where a draft would be.
    private var localDrafts: [StoredDraft] {
        guard status == nil || status == .draft else { return [] }
        return model.drafts.newPosts.filter { item in
            item.draft.isPage == isPage
                && (store.search.isEmpty || item.draft.title.localizedCaseInsensitiveContains(store.search))
        }
    }

    var body: some View {
        @Bindable var store = store
        List(selection: $store.selection) {
            ForEach(localDrafts, id: \.key) { item in
                LocalDraftRow(item: item)
                    .tag(PostSelection.local(item.key))
                    .contextMenu { Button("Discard Local Draft…", role: .destructive) { pendingDiscard = item.key } }
            }
            ForEach(filtered) { post in
                PostRow(post: post, hasLocalEdits: model.drafts.draft(for: post.uid) != nil)
                    .tag(PostSelection.post(post.uid))
                    .contextMenu { contextMenu(for: post) }
            }
            if store.nextPage != nil {
                Button(store.loading ? "Loading…" : "Load more") { Task { await store.loadMore() } }
                    .disabled(store.loading)
                    .buttonStyle(.link)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                FilterField(text: $store.search, prompt: "Filter by title or tag")
                if let error = store.error { ErrorBanner(message: error) { store.error = nil } }
            }
        }
        .overlay {
            if store.posts.isEmpty && localDrafts.isEmpty && store.loading {
                ProgressView()
            } else if store.posts.isEmpty && localDrafts.isEmpty && store.error == nil {
                ContentUnavailableView(isPage ? "No pages" : "No posts", systemImage: "doc")
            }
        }
        // A row inserted while it's already selected keeps the default height (24) and gets cut off.
        .environment(\.defaultMinListRowHeight, 48)
        .navigationTitle(title)
        .navigationSubtitle(store.total.map { "\($0) total" } ?? "")
        .toolbar {
            ToolbarItemGroup {
                Button {
                    Task { await store.reload() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .keyboardShortcut("r")
                .disabled(store.loading)
                .help("Reload the list (⌘R)")
                Button {
                    store.selection = .local(DraftStore.makeNewKey())
                } label: {
                    Label(isPage ? "New Page" : "New Post", systemImage: "square.and.pencil")
                }
                .keyboardShortcut("n")
                .help(isPage ? "Write a new page (⌘N)" : "Write a new post (⌘N)")
            }
        }
        .task(id: "\(status?.rawValue ?? "all")-\(isPage)") {
            await store.show(client: client, status: status, isPage: isPage)
        }
        .confirmationDialog(
            "Discard this local draft?",
            isPresented: Binding(get: { pendingDiscard != nil }, set: { if !$0 { pendingDiscard = nil } })
        ) {
            Button("Discard", role: .destructive) {
                if let key = pendingDiscard {
                    if store.selection == .local(key) { store.selection = nil }
                    model.drafts.discard(key: key)
                }
            }
        } message: {
            Text("It was never saved to Bear, so this can't be undone.")
        }
        .confirmationDialog(
            "Delete “\(pendingDelete?.title ?? "")” for good?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
        ) {
            Button("Delete", role: .destructive) {
                if let post = pendingDelete {
                    Task { if await store.delete(post) { model.drafts.discard(key: post.uid) } }
                }
            }
        } message: {
            Text("Bear has no trash. This can't be undone.")
        }
    }

    @ViewBuilder private func contextMenu(for post: Post) -> some View {
        if let url = post.url.flatMap(URL.init(string:)) {
            Button("Open in Browser") { NSWorkspace.shared.open(post.previewURL ?? url) }
            Button("Copy Link") { copy(url.absoluteString) }
        }
        if let shareURL = post.shareURL {
            ShareLink(item: shareURL)
        }
        if let preview = post.previewURL {
            Button("Copy Draft Preview Link") { copy(preview.absoluteString) }
        }
        Divider()
        Button(post.status == .draft ? "Publish" : "Unpublish") {
            Task { await store.setPublished(post, post.status == .draft) }
        }
        Divider()
        Button("Delete…", role: .destructive) { pendingDelete = post }
    }
}

struct PostDetailColumn: View {
    let client: BearClient
    @Environment(AppModel.self) private var model

    var body: some View {
        let store = model.posts
        switch store.selection {
        case .post(let uid):
            PostEditorView(
                client: client, drafts: model.drafts, uid: uid, draftKey: uid, isPage: store.isPage,
                onSaved: { store.saved($0) }, onDeleted: store.deleted
            )
            .id(uid)
        case .local(let key):
            PostEditorView(
                client: client, drafts: model.drafts, uid: nil, draftKey: key, isPage: store.isPage,
                onSaved: { store.saved($0, from: key) }, onDeleted: store.deleted
            )
            .id(key)
        case nil:
            ContentUnavailableView {
                Label("No selection", systemImage: "doc.text")
            } description: {
                Text("Pick a post, or press ⌘N to write a new one.")
            }
        }
    }
}

struct PostRow: View {
    let post: Post
    var hasLocalEdits = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(post.title.isEmpty ? "Untitled" : post.title)
                .font(.headline)
                .lineLimit(2)
            HStack(spacing: 6) {
                StatusBadge(status: post.status)
                if hasLocalEdits {
                    Text("Unsaved").font(.caption2.weight(.semibold)).foregroundStyle(.orange)
                        .help("You have edits to this post that aren't saved to Bear yet.")
                }
                if let date = post.publishedDate ?? post.lastModified {
                    Text(date, format: .dateTime.day().month(.abbreviated).year())
                }
                if let tags = post.tags, !tags.isEmpty {
                    Text(tags.map { "#\($0)" }.joined(separator: " ")).lineLimit(1)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
    }
}

/// A post that only exists on this Mac (unsaved, never sent to Bear).
struct LocalDraftRow: View {
    let item: StoredDraft

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(item.draft.title.isEmpty ? "Untitled" : item.draft.title)
                .font(.headline)
                .lineLimit(2)
            HStack(spacing: 6) {
                Text("Local draft")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Color.purple.opacity(0.18), in: Capsule())
                    .foregroundStyle(.purple)
                Text(item.savedAt, format: .dateTime.day().month(.abbreviated).hour().minute())
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
        .help("Only on this Mac. Save it to send it to Bear as a draft.")
    }
}

struct StatusBadge: View {
    let status: PostStatus

    var body: some View {
        Text(status.rawValue.capitalized)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color)
    }

    private var color: Color {
        switch status {
        case .draft: return .orange
        case .published: return .green
        case .scheduled: return .blue
        }
    }
}
