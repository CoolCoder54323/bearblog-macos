import SwiftUI

struct BlogFields: Equatable {
    var title = ""
    var author = ""
    var content = ""
    var favicon = ""
    var metaDescription = ""
    var metaImage = ""
    var nav = ""
    var customStyles = ""
    var robotsTxt = ""
    var dateFormat = ""

    init() {}
    init(_ s: BlogSettings) {
        title = s.title ?? ""
        author = s.author ?? ""
        content = s.content ?? ""
        favicon = s.favicon ?? ""
        metaDescription = s.metaDescription ?? ""
        metaImage = s.metaImage ?? ""
        nav = s.nav ?? ""
        customStyles = s.customStyles ?? ""
        robotsTxt = s.robotsTxt ?? ""
        dateFormat = s.dateFormat ?? ""
    }

    /// Only the changed fields, so PATCH leaves the rest alone.
    func changes(from o: BlogFields) -> BlogSettingsInput {
        func diff(_ k: KeyPath<BlogFields, String>) -> String? { self[keyPath: k] == o[keyPath: k] ? nil : self[keyPath: k] }
        return BlogSettingsInput(
            title: diff(\.title), content: diff(\.content), favicon: diff(\.favicon), author: diff(\.author),
            metaDescription: diff(\.metaDescription), metaImage: diff(\.metaImage), nav: diff(\.nav),
            customStyles: diff(\.customStyles), robotsTxt: diff(\.robotsTxt), dateFormat: diff(\.dateFormat)
        )
    }
}

enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "General", home = "Home Page", nav = "Navigation", styles = "Theme CSS", robots = "robots.txt"
    var id: Self { self }

    var icon: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .home: return "house"
        case .nav: return "list.bullet"
        case .styles: return "paintbrush"
        case .robots: return "text.page"
        }
    }

    var summary: String {
        switch self {
        case .general: return "Title, author, description, favicon, date format"
        case .home: return "Your home page, in Markdown"
        case .nav: return "Navigation links, in Markdown"
        case .styles: return "Your theme's custom CSS"
        case .robots: return "Instructions for search crawlers"
        }
    }
}

@MainActor
@Observable
final class BlogSettingsStore {
    private(set) var client: BearClient?
    var original = BlogFields()
    var fields = BlogFields()
    var lastModified: Date?
    var tab: SettingsTab? = .general
    var loading = false
    var saving = false
    var error: String?
    var savedNote = false

    var isDirty: Bool { fields != original }

    func show(client: BearClient) async {
        guard self.client !== client else { return }
        self.client = client
        await load()
    }

    func reset() {
        client = nil
        original = BlogFields()
        fields = original
        lastModified = nil
    }

    func load() async {
        guard let client else { return }
        loading = true
        error = nil
        defer { loading = false }
        do {
            let settings = try await client.blog()
            original = BlogFields(settings)
            fields = original
            lastModified = settings.lastModified
        } catch is CancellationError {
            // The view went away; it loads again when it comes back.
        } catch {
            self.error = error.localizedDescription
        }
    }

    func save() async {
        guard let client else { return }
        saving = true
        error = nil
        defer { saving = false }
        do {
            let settings = try await client.updateBlog(fields.changes(from: original))
            original = fields
            lastModified = settings.lastModified
            savedNote = true
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            savedNote = false
        } catch {
            self.error = error.localizedDescription
        }
    }
}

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
            if let error = store.error { ErrorBanner(message: error) { store.error = nil } }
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
                .disabled(store.loading)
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
                        baseURL: client.blogURL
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
        .overlay { if store.loading { ProgressView() } }
        .navigationTitle(store.tab?.rawValue ?? "")
        .toolbar {
            ToolbarItemGroup {
                if store.savedNote { Text("Saved").foregroundStyle(.secondary) }
                Button {
                    store.fields = store.original
                } label: {
                    Label("Revert", systemImage: "arrow.uturn.backward")
                }
                .disabled(!store.isDirty)
                .help("Discard unsaved changes")
                Button {
                    Task { await store.save() }
                } label: {
                    if store.saving { ProgressView().controlSize(.small) } else { Text("Save") }
                }
                .buttonStyle(.borderedProminent)
                .tint(.blue)
                .keyboardShortcut("s")
                .disabled(!store.isDirty || store.saving)
                .help("Save blog settings (⌘S)")
            }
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
