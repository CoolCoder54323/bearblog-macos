import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct PostEditorView: View {
    let client: BearClient
    let uid: String?
    /// Where unsaved edits are kept: the post's uid, or `new-<UUID>` for a post not on Bear yet.
    let draftKey: String
    let defaultIsPage: Bool
    var onSaved: (Post) -> Void
    var onDeleted: (String) -> Void

    enum Layout: String, CaseIterable { case edit = "Edit", split = "Split", preview = "Preview" }

    @Environment(AppModel.self) private var model
    @AppStorage(Prefs.editorLayout) private var layout: Layout = .split
    @AppStorage(Prefs.editorFontSize) private var fontSize: Double = 14
    @AppStorage(Prefs.editorMonospaced) private var monospaced = true
    @AppStorage(Prefs.previewHardBreaks) private var hardBreaks = true
    @State private var post: Post?
    @State private var original: PostDraft?
    @State private var draft = PostDraft()
    @State private var loading = false
    @State private var saving = false
    @State private var error: String?
    @State private var showInspector = false // opt-in: keeps the default view to list + editor
    @State private var showMediaPicker = false
    @State private var confirmDelete = false
    @State private var previewHTML = ""
    @State private var loaded = false
    @State private var wasDeleted = false
    @State private var baseModified: Date?
    @State private var restoreNote: RestoreNote?

    private enum RestoreNote { case restored, outdated }
    private var drafts: DraftStore { model.drafts }

    private var isDirty: Bool { original == nil ? !draft.title.isEmpty || !draft.content.isEmpty : draft != original }

    var body: some View {
        VStack(spacing: 0) {
            if let error { ErrorBanner(message: error) { self.error = nil } }
            if let restoreNote { restoreBanner(restoreNote) }
            TextField("Title", text: $draft.title, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 24, weight: .bold))
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 8)
            if isDirty {
                Text("Unsaved changes · kept on this Mac").font(.caption).foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20).padding(.bottom, 6)
            }
            Divider()
            editorBody
        }
        .overlay { if loading { ProgressView() } }
        .inspector(isPresented: $showInspector) {
            inspector.inspectorColumnWidth(min: 240, ideal: 280, max: 380)
        }
        .toolbar { toolbar }
        .task { await load() }
        .task(id: draft) {
            // Keep unsaved edits on disk shortly after typing stops.
            guard loaded else { return }
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { persistDraft() }
        }
        .onDisappear { if loaded { persistDraft() } }
        .onChange(of: draft.content, initial: true) { renderPreview() }
        .onChange(of: draft.title) { renderPreview() }
        .onChange(of: hardBreaks) { renderPreview() }
        .confirmationDialog("Delete “\(draft.title)” for good?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { Task { await delete() } }
        } message: {
            Text("Bear has no trash. This can't be undone.")
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            uploadDropped(providers)
            return true
        }
    }

    // MARK: Editor

    @ViewBuilder private var editorBody: some View {
        // Split needs room for two panes. When the inspector or a narrow window leaves less than this,
        // show only the editor instead of squeezing both (the chosen layout is kept for when there is room).
        GeometryReader { geo in
            switch layout {
            case .edit:
                textEditor
            case .preview:
                HTMLView(html: previewHTML, baseURL: client.blogURL)
            case .split:
                if geo.size.width < 560 {
                    textEditor
                } else {
                    HSplitView {
                        textEditor.frame(minWidth: 240)
                        HTMLView(html: previewHTML, baseURL: client.blogURL).frame(minWidth: 240)
                    }
                }
            }
        }
    }

    private var textEditor: some View {
        TextEditor(text: $draft.content)
            .font(.system(size: fontSize, design: monospaced ? .monospaced : .default))
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color(nsColor: .textBackgroundColor))
    }

    private func renderPreview() {
        let body = MarkdownRenderer.shared.render(draft.content, hardBreaks: hardBreaks)
        previewHTML = PreviewDocument.wrap(title: draft.title, body: body)
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem {
            Picker("Layout", selection: $layout) {
                Image(systemName: "pencil").tag(Layout.edit).help("Editor only")
                Image(systemName: "rectangle.split.2x1").tag(Layout.split).help("Editor and preview side by side")
                Image(systemName: "eye").tag(Layout.preview).help("Preview only")
            }
            .pickerStyle(.segmented)
            .fixedSize()
            .help("Editor layout")
        }
        ToolbarItemGroup {
            Button {
                showMediaPicker = true
            } label: {
                Label("Insert Media", systemImage: "photo.badge.plus")
            }
            .help("Insert an image or file from your media library, or upload one")
            .popover(isPresented: $showMediaPicker) {
                MediaPicker(client: client) { file in
                    insert(file.markdown)
                    showMediaPicker = false
                }
                .frame(width: 420, height: 380)
            }
            if let url = post?.url.flatMap(URL.init(string:)) {
                Button {
                    NSWorkspace.shared.open(post?.previewURL ?? url)
                } label: {
                    Label("Open in Browser", systemImage: "safari")
                }
                .help(post?.status == .draft ? "Open the draft preview in your browser" : "Open the post in your browser")
            }
            Button {
                Task { await save(publish: nil) }
            } label: {
                Text(draft.publish ? "Save" : "Save Draft")
            }
            .buttonStyle(.borderedProminent)
            .tint(.blue)
            .keyboardShortcut("s")
            .disabled(!isDirty || saving || draft.title.isEmpty)
            .help(uid == nil ? "Save as a draft (⌘S)" : "Save changes (⌘S)")

            Button {
                Task { await save(publish: !draft.publish) }
            } label: {
                if saving {
                    ProgressView().controlSize(.small)
                } else {
                    Text(draft.publish ? "Unpublish" : (draft.hasDate && draft.publishedDate > Date() ? "Schedule" : "Publish"))
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(publishTint)
            .disabled(saving || draft.title.isEmpty)
            .help(draft.publish ? "Save and turn back into a draft (⇧⌘P)" : "Save and publish (⇧⌘P)")
            .keyboardShortcut("p", modifiers: [.command, .shift])

            Button {
                showInspector.toggle()
            } label: {
                Label("Details", systemImage: "sidebar.right")
            }
            .help(showInspector ? "Hide post details" : "Show post details: slug, tags, date, SEO…")
        }
    }

    // MARK: Inspector

    /// Approximation of the slug Bear generates from the title (the server has the final say).
    private var slugPreview: String {
        let folded = draft.title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).lowercased()
        let dashed = folded.map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
        return dashed.split(separator: "-").joined(separator: "-")
    }

    /// Save is blue (keeps the current state). The second button changes state:
    /// green = go live, indigo = schedule for later, orange = take it down.
    private var publishTint: Color {
        if draft.publish { return .orange }
        return draft.hasDate && draft.publishedDate > Date() ? .indigo : .green
    }

    private var wordCount: Int { draft.content.split { $0.isWhitespace || $0.isNewline }.count }

    /// Rough estimate: average silent reading speed is ~238 wpm (Brysbaert, 2019).
    private var readingTime: String {
        let minutes = Double(wordCount) / 238
        if wordCount == 0 { return "–" }
        return minutes < 1 ? "< 1 min" : "≈ \(Int(minutes.rounded())) min"
    }

    private var inspector: some View {
        Form {
            Section("Status") {
                if let post {
                    LabeledContent("Status") { StatusBadge(status: post.status) }
                } else {
                    Text("New, unsaved").foregroundStyle(.secondary)
                }
                Toggle("Published", isOn: $draft.publish)
                    .help("Off keeps the post as a draft. On makes it live.")
                Toggle("Set publish date", isOn: $draft.hasDate)
                    .help("Leave off to publish now. Set a date to backdate, or to schedule a post for the future.")
                if draft.hasDate {
                    DatePicker("Date", selection: $draft.publishedDate)
                    if draft.publishedDate > Date() {
                        Text("A future date on a published post schedules it.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Toggle("Is a page", isOn: $draft.isPage)
                    .help(
                        "Pages are left out of the blog list and RSS feed, and show no title or date. Link them from your navigation, e.g. [About](/about/)."
                    )
                Toggle("Discoverable", isOn: $draft.discoverable)
                    .help("Lets the post appear on Bear’s discovery feed. Turn off to exclude it and hide its upvote button.")
            }
            Section("Post") {
                TextField("Slug", text: $draft.slug, prompt: Text(slugPreview.isEmpty ? "from title" : slugPreview))
                    .help(
                        "The post’s path, e.g. i-like-bears gives yourblog/i-like-bears. Generated from the title if empty. Paths like blog/i-like-bears work too."
                    )
                TextField("Tags", text: $draft.tags, prompt: Text("comma, separated"))
                    .help("Comma-separated tags. They create filter links on the blog list and can power custom post lists.")
                TextField("Description", text: $draft.metaDescription, axis: .vertical)
                    .help("Shown in search results and link previews. Defaults to the first 160 characters of the post.")
                TextField("Meta image", text: $draft.metaImage, prompt: Text(verbatim: "https://…"))
                    .help("Image URL shown when the post is shared on social media or in messaging apps.")
            }
            Section("Advanced") {
                TextField("Alias", text: $draft.alias)
                    .help("An old path that should forward to this post, e.g. 2012/01/02/cool-post.html. Useful when migrating to Bear.")
                TextField("Canonical URL", text: $draft.canonicalUrl)
                    .help(
                        "Only set this if the post is a repost. Point it at the original so search engines index that one. Empty means this post."
                    )
                TextField("Class name", text: $draft.className)
                    .help("A CSS class added to the post’s root element, for styling this post in your theme CSS.")
                TextField("Language", text: $draft.lang, prompt: Text("en"))
                    .help("HTML lang attribute for this post, e.g. en or pt. Defaults to your blog’s language.")
            }
            Section {
                Link("What do these fields mean?", destination: URL(string: "https://docs.bearblog.dev/post/")!)
                    .font(.caption)
            } footer: {
                Text("Hover over a field for a short explanation.").font(.caption)
            }
            Section("Stats") {
                LabeledContent("Words") { Text("\(wordCount)") }
                LabeledContent("Reading time") { Text(readingTime) }
                    .help("Estimate at about 238 words per minute, the average adult silent reading speed for non-fiction.")
            }
            if let post {
                Section("Info") {
                    if let url = post.url {
                        LabeledContent("URL") {
                            Button(url) { copy(url) }.buttonStyle(.link).lineLimit(1).help("Copy")
                        }
                    }
                    if let preview = post.previewURL {
                        Button("Copy draft preview link") { copy(preview.absoluteString) }
                    }
                    if let modified = post.lastModified {
                        LabeledContent("Modified") { Text(modified, format: .dateTime) }
                    }
                    Button("Delete Post…", role: .destructive) { confirmDelete = true }
                        .foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Actions

    private func load() async {
        guard let uid else {
            var fresh = PostDraft(isPage: defaultIsPage)
            if let stored = drafts.draft(for: draftKey) {
                fresh = stored.draft
                restoreNote = .restored
            }
            draft = fresh
            loaded = true
            return
        }
        loading = true
        defer { loading = false }
        do {
            let fetched = try await client.post(uid: uid)
            post = fetched
            let fromServer = PostDraft(fetched)
            original = fromServer
            baseModified = fetched.lastModified
            draft = fromServer
            if let stored = drafts.draft(for: draftKey) {
                if stored.draft == fromServer {
                    drafts.remove(key: draftKey)
                } else {
                    draft = stored.draft
                    let changedElsewhere = (fetched.lastModified ?? .distantPast) > (stored.base ?? .distantPast)
                    restoreNote = changedElsewhere ? .outdated : .restored
                    baseModified = stored.base
                }
            }
            loaded = true
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Writes the draft to disk while it differs from what Bear has; removes the file when it doesn't.
    private func persistDraft() {
        guard !wasDeleted else { return }
        if isDirty {
            drafts.save(key: draftKey, draft: draft, base: baseModified)
        } else {
            drafts.remove(key: draftKey)
        }
    }

    @ViewBuilder private func restoreBanner(_ note: RestoreNote) -> some View {
        HStack(spacing: 10) {
            Image(systemName: note == .outdated ? "exclamationmark.triangle.fill" : "clock.arrow.circlepath")
                .foregroundStyle(note == .outdated ? .orange : .secondary)
            Text(
                note == .outdated
                    ? "This post changed on Bear after you started these edits. Saving will overwrite those changes."
                    : "Restored your unsaved changes."
            )
            .font(.callout)
            Spacer()
            Button(note == .outdated ? "Use Bear's version" : "Discard changes") {
                draft = original ?? PostDraft(isPage: defaultIsPage)
                drafts.remove(key: draftKey)
                restoreNote = nil
            }
            Button("Keep") { restoreNote = nil }
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
        .background(.quaternary)
    }

    private func save(publish: Bool?) async {
        saving = true
        error = nil
        defer { saving = false }
        var target = draft
        if let publish { target.publish = publish }
        do {
            let result: Post
            if let uid {
                result = try await client.updatePost(uid: uid, target.input(comparedTo: original))
            } else {
                result = try await client.createPost(target.input(comparedTo: nil))
            }
            var merged = result
            if merged.content == nil { merged.content = target.content }
            post = merged
            baseModified = merged.lastModified
            restoreNote = nil
            drafts.remove(key: draftKey)
            let saved = PostDraft(merged)
            original = saved
            draft = saved
            onSaved(merged)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func delete() async {
        guard let uid else { return }
        do {
            try await client.deletePost(uid: uid)
            wasDeleted = true
            drafts.remove(key: draftKey)
            onDeleted(uid)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func insert(_ snippet: String) {
        if !draft.content.isEmpty && !draft.content.hasSuffix("\n") { draft.content += "\n" }
        draft.content += snippet + "\n"
    }

    private func uploadDropped(_ providers: [NSItemProvider]) {
        for provider in providers {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in
                    do {
                        let file = try await client.uploadMedia(fileURL: url)
                        insert(file.markdown)
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
            }
        }
    }
}
