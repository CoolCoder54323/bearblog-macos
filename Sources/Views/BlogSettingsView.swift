import SwiftUI

struct SettingsTabColumn: View {
    let client: BearClient
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var store = model.settings
        List(selection: $store.tab) {
            ForEach(SettingsTab.allCases) { tab in
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tab.rawValue).font(.headline)
                        Text(tab.summary).font(.caption).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: tab.icon)
                }
                .padding(.vertical, 3)
                .tag(tab)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if store.loaded, let error = store.error { ErrorBanner(message: error) { store.error = nil } }
        }
        .navigationTitle("Blog Settings")
        .navigationSubtitle(store.lastModified.map { "Modified \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "")
        .toolbar {
            ToolbarItem {
                Button {
                    Task { await store.load() }
                } label: {
                    Label("Reload", systemImage: "arrow.clockwise")
                }
                .disabled(store.loading || store.saving)
                .help(store.isDirty ? "Reload from Bear (discards unsaved changes)" : "Reload settings from Bear")
            }
        }
        .task { await store.show(client: client) }
    }
}

struct SettingsEditorColumn: View {
    let client: BearClient
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var store = model.settings
        Group {
            if store.loaded {
                editor
            } else if let error = store.error {
                ContentUnavailableView {
                    Label("Couldn't load your settings", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error)
                } actions: {
                    Button("Try Again") { Task { await store.load() } }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .disabled(store.loading)
        .navigationTitle(store.tab?.rawValue ?? "")
        .toolbar {
            ToolbarItemGroup {
                if store.savedNote { Text("Saved").foregroundStyle(.secondary) }
                Button {
                    store.fields = store.original
                } label: {
                    Label("Revert", systemImage: "arrow.uturn.backward")
                }
                .disabled(!store.isDirty || store.loading)
                .help("Discard unsaved changes")
                Button {
                    Task { await store.save() }
                } label: {
                    if store.saving { ProgressView().controlSize(.small) } else { Text("Save") }
                }
                .buttonStyle(.borderedProminent)
                .tint(.blue)
                .keyboardShortcut("s")
                .disabled(!store.isDirty || store.saving || store.loading)
                .help("Save blog settings (⌘S)")
            }
        }
    }

    @ViewBuilder private var editor: some View {
        @Bindable var store = model.settings
        switch store.tab ?? .general {
        case .general:
            Form {
                TextField("Title", text: $store.fields.title)
                TextField("Author", text: $store.fields.author, prompt: Text("Credited in feeds and metadata"))
                TextField("Description", text: $store.fields.metaDescription, axis: .vertical)
                TextField("Meta image", text: $store.fields.metaImage, prompt: Text(verbatim: "https://…"))
                TextField("Favicon", text: $store.fields.favicon, prompt: Text("an emoji or URL"))
                TextField("Date format", text: $store.fields.dateFormat, prompt: Text("d M, Y"))
            }
            .formStyle(.grouped)
        case .home:
            HSplitView {
                code($store.fields.content)
                HTMLView(
                    html: PreviewDocument.wrap(title: "", body: MarkdownRenderer.shared.render(store.fields.content, hardBreaks: true)),
                    baseURL: client.blogURL, updatesInPlace: true
                )
                .frame(minWidth: 240)
            }
        case .nav:
            code($store.fields.nav, hint: "Markdown links, e.g. [Home](/) [Blog](/blog/)")
        case .styles:
            code($store.fields.customStyles)
        case .robots:
            code($store.fields.robotsTxt)
        }
    }

    private func code(_ text: Binding<String>, hint: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let hint { Text(hint).font(.caption).foregroundStyle(.secondary).padding(8) }
            TextEditor(text: text)
                .font(.system(size: 13, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(Color(nsColor: .textBackgroundColor))
        }
        .frame(minWidth: 240)
    }
}
