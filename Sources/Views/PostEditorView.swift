import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct PostEditorView: View {
    let client: BearClient
    var onSaved: (Post) -> Void
    var onDeleted: (String) -> Void

    enum Layout: String, CaseIterable { case edit = "Edit", split = "Split", preview = "Preview" }

    @AppStorage(Prefs.editorLayout) private var layout: Layout = .split
    @AppStorage(Prefs.editorFontSize) private var fontSize: Double = 14
    @AppStorage(Prefs.editorMonospaced) private var monospaced = true
    @AppStorage(Prefs.previewHardBreaks) private var hardBreaks = true
    @State private var editor: PostEditorStore
    @State private var showInspector = false // opt-in: keeps the default view to list + editor
    @State private var showMediaPicker = false
    @State private var confirmDelete = false
    @State private var previewHTML = ""

    init(
        client: BearClient, drafts: DraftStore, uid: String?, draftKey: String, isPage: Bool,
        onSaved: @escaping (Post) -> Void, onDeleted: @escaping (String) -> Void
    ) {
        self.client = client
        self.onSaved = onSaved
        self.onDeleted = onDeleted
        _editor = State(
            initialValue: PostEditorStore(client: client, drafts: drafts, uid: uid, draftKey: draftKey, isPage: isPage))
    }

    private var draft: PostDraft { editor.draft }

    var body: some View {
        Group {
            if editor.loaded {
                content
            } else if let error = editor.error {
                failedToLoad(error)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .inspector(isPresented: $showInspector) {
            inspector.disabled(!editor.loaded).inspectorColumnWidth(min: 240, ideal: 280, max: 380)
        }
        .toolbar { toolbar }
        .task { await editor.load() }
        .task(id: draft) { await editor.autosave() }
        .onDisappear { editor.persist() }
        .onChange(of: draft.content, initial: true) { renderPreview() }
        .onChange(of: layout) { renderPreview() }
        .onChange(of: draft.title) { renderPreview() }
        .onChange(of: hardBreaks) { renderPreview() }
        .confirmationDialog("Delete “\(draft.title)” for good?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) {
                Task { if await editor.delete(), let uid = editor.uid { onDeleted(uid) } }
            }
        } message: {
            Text("Bear has no trash. This can't be undone.")
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard editor.loaded else { return false }
            uploadDropped(providers)
            return true
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            if let error = editor.error { ErrorBanner(message: error) { editor.error = nil } }
            if let note = editor.restoreNote { restoreBanner(note) }
            TextField("Title", text: $editor.draft.title, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 24, weight: .bold))
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 8)
            if editor.isDirty {
                Text(
                    editor.keepError.map { "Unsaved changes · couldn't be kept on this Mac: \($0)" } ?? "Unsaved changes · kept on this Mac"
                )
                .font(.caption).foregroundStyle(editor.keepError == nil ? .orange : .red)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20).padding(.bottom, 6)
            }
            Divider()
            editorBody
        }
    }

    /// No editor here: saving over a post that didn't load would replace it.
    private func failedToLoad(_ error: String) -> some View {
        ContentUnavailableView {
            Label("Couldn't load this post", systemImage: "exclamationmark.triangle")
        } description: {
            Text(editor.hasStoredEdits ? "\(error)\nYour unsaved edits are safe on this Mac." : error)
        } actions: {
            Button("Try Again") { Task { await editor.load() } }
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
                HTMLView(html: previewHTML, baseURL: client.blogURL, updatesInPlace: true)
            case .split:
                if geo.size.width < 560 {
                    textEditor
                } else {
                    HSplitView {
                        textEditor.frame(minWidth: 240)
                        HTMLView(html: previewHTML, baseURL: client.blogURL, updatesInPlace: true).frame(minWidth: 240)
                    }
                }
            }
        }
    }

    private var textEditor: some View {
        TextEditor(text: $editor.draft.content)
            .font(.system(size: fontSize, design: monospaced ? .monospaced : .default))
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color(nsColor: .textBackgroundColor))
    }

    private func renderPreview() {
        guard layout != .edit else { return }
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
            .disabled(!editor.loaded)
            .help("Insert an image or file from your media library, or upload one")
            .popover(isPresented: $showMediaPicker) {
                MediaPicker(client: client) { file in
                    editor.insert(file.markdown)
                    showMediaPicker = false
                }
                .frame(width: 420, height: 380)
            }
            if let url = editor.post?.url.flatMap(URL.init(string:)) {
                Button {
                    NSWorkspace.shared.open(editor.post?.previewURL ?? url)
                } label: {
                    Label("Open in Browser", systemImage: "safari")
                }
                .help(editor.post?.status == .draft ? "Open the draft preview in your browser" : "Open the post in your browser")
            }
            Button {
                Task { await save(publish: nil) }
            } label: {
                Text(draft.publish ? "Save" : "Save Draft")
            }
            .buttonStyle(.borderedProminent)
            .tint(.blue)
            .keyboardShortcut("s")
            .disabled(!editor.loaded || !editor.isDirty || editor.saving || draft.title.isEmpty)
            .help(editor.uid == nil ? "Save as a draft (⌘S)" : "Save changes (⌘S)")

            Button {
                Task { await save(publish: !draft.publish) }
            } label: {
                if editor.saving {
                    ProgressView().controlSize(.small)
                } else {
                    Text(draft.publish ? "Unpublish" : (draft.hasDate && draft.publishedDate > Date() ? "Schedule" : "Publish"))
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(publishTint)
            .disabled(!editor.loaded || editor.saving || draft.title.isEmpty)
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

    /// Save is blue (keeps the current state). The second button changes state:
    /// green = go live, indigo = schedule for later, orange = take it down.
    private var publishTint: Color {
        if draft.publish { return .orange }
        return draft.hasDate && draft.publishedDate > Date() ? .indigo : .green
    }

    private var inspector: some View {
        Form {
            Section("Status") {
                if let post = editor.post {
                    LabeledContent("Status") { StatusBadge(status: post.status) }
                } else {
                    Text("New, unsaved").foregroundStyle(.secondary)
                }
                Toggle("Published", isOn: $editor.draft.publish)
                    .help("Off keeps the post as a draft. On makes it live.")
                Toggle("Set publish date", isOn: $editor.draft.hasDate)
                    .disabled(!editor.canRemoveDate)
                    .help(
                        editor.canRemoveDate
                            ? "Leave off to publish now. Set a date to backdate, or to schedule a post for the future."
                            : "Bear can't remove a post's date, but you can change it.")
                if draft.hasDate {
                    DatePicker("Date", selection: $editor.draft.publishedDate)
                    Button("Set to Now") { editor.draft.publishedDate = Date() }
                        .help("Publishes a scheduled post right away when you save")
                    if draft.publishedDate > Date() {
                        Text("A future date on a published post schedules it.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Toggle("Is a page", isOn: $editor.draft.isPage)
                    .help(
                        "Pages are left out of the blog list and RSS feed, and show no title or date. Link them from your navigation, e.g. [About](/about/)."
                    )
                Toggle("Discoverable", isOn: $editor.draft.discoverable)
                    .help("Lets the post appear on Bear’s discovery feed. Turn off to exclude it and hide its upvote button.")
            }
            Section("Post") {
                TextField("Slug", text: $editor.draft.slug, prompt: Text(draft.slugPreview.isEmpty ? "from title" : draft.slugPreview))
                    .help(
                        "The post’s path, e.g. i-like-bears or blog/i-like-bears. Generated from the title if empty."
                    )
                TextField("Tags", text: $editor.draft.tags, prompt: Text("comma, separated"))
                    .help("Comma-separated tags. They create filter links on the blog list and can power custom post lists.")
                TextField("Description", text: $editor.draft.metaDescription, axis: .vertical)
                    .help("Shown in search results and link previews. Defaults to the first 160 characters of the post.")
                TextField("Meta image", text: $editor.draft.metaImage, prompt: Text(verbatim: "https://…"))
                    .help("Image URL shown when the post is shared on social media or in messaging apps.")
            }
            Section("Advanced") {
                TextField("Alias", text: $editor.draft.alias)
                    .help("An old path that should forward to this post, e.g. 2012/01/02/cool-post.html. Useful when migrating to Bear.")
                TextField("Canonical URL", text: $editor.draft.canonicalUrl)
                    .help(
                        "Only set this if the post is a repost. Point it at the original so search engines index that one. Empty means this post."
                    )
                TextField("Class name", text: $editor.draft.className)
                    .help("A CSS class added to the post’s root element, for styling this post in your theme CSS.")
                TextField("Language", text: $editor.draft.lang, prompt: Text("en"))
                    .help("HTML lang attribute for this post, e.g. en or pt. Defaults to your blog’s language.")
            }
            Section {
                Link("What do these fields mean?", destination: URL(string: "https://docs.bearblog.dev/post/")!)
                    .font(.caption)
            } footer: {
                Text("Hover over a field for a short explanation.").font(.caption)
            }
            Section("Stats") {
                LabeledContent("Words") { Text("\(draft.wordCount)") }
                LabeledContent("Reading time") { Text(draft.readingTime) }
                    .help("Estimate at about 238 words per minute, the average adult silent reading speed for non-fiction.")
            }
            if let post = editor.post {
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

    @ViewBuilder private func restoreBanner(_ note: PostEditorStore.RestoreNote) -> some View {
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
                editor.discardEdits()
            }
            Button("Keep") { editor.restoreNote = nil }
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
        .background(.quaternary)
    }

    private func save(publish: Bool?) async {
        if let saved = await editor.save(publish: publish) { onSaved(saved) }
    }

    private func uploadDropped(_ providers: [NSItemProvider]) {
        for provider in providers {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { await editor.upload(url) }
            }
        }
    }
}
