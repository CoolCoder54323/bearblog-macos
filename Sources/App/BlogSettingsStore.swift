import Foundation
import Observation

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
    var fields = BlogFields()
    private(set) var original = BlogFields()
    private(set) var lastModified: Date?
    var tab: SettingsTab? = .general
    /// Until this is true the fields are blank, and saving them could wipe the blog's settings.
    private(set) var loaded = false
    private(set) var loading = false
    private(set) var saving = false
    private(set) var savedNote = false
    var error: String?

    private var client: BearClient?
    /// Goes up with every load or reset, so the reply to a replaced request is ignored.
    private var generation = 0
    private var noteTimer: Task<Void, Never>?

    var isDirty: Bool { fields != original }

    func show(client: BearClient) async {
        guard self.client !== client || !loaded else { return }
        if self.client !== client { reset() }
        self.client = client
        await load()
    }

    func reset() {
        generation += 1
        client = nil
        fields = BlogFields()
        original = fields
        lastModified = nil
        loaded = false
        loading = false
        error = nil
    }

    func load() async {
        guard let client else { return }
        generation += 1
        let current = generation
        loading = true
        error = nil
        defer { if current == generation { loading = false } }
        do {
            let settings = try await client.blog()
            guard current == generation else { return }
            original = BlogFields(settings)
            fields = original
            lastModified = settings.lastModified
            loaded = true
        } catch is CancellationError {
            // The view went away; `show` loads again when it comes back.
        } catch {
            if current == generation { self.error = error.localizedDescription }
        }
    }

    /// Anything typed while the request runs stays an unsaved edit.
    func save() async {
        guard let client, loaded, !saving else { return }
        saving = true
        error = nil
        defer { saving = false }
        let sent = fields
        do {
            let settings = try await client.updateBlog(sent.changes(from: original))
            guard self.client === client else { return }
            original = sent
            lastModified = settings.lastModified
            showSavedNote()
        } catch {
            if self.client === client { self.error = error.localizedDescription }
        }
    }

    private func showSavedNote() {
        savedNote = true
        noteTimer?.cancel()
        noteTimer = Task {
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { savedNote = false }
        }
    }
}
