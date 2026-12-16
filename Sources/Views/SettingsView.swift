import AppKit
import SwiftUI

/// UserDefaults keys for app preferences (read with @AppStorage).
enum Prefs {
    static let appearance = "app.appearance"
    static let startSection = "app.startSection"
    static let checkForUpdates = "app.checkForUpdates"
    static let linksInBackground = "app.openLinksInBackground"
    static let editorLayout = "editor.layout"
    static let editorFontSize = "editor.fontSize"
    static let editorMonospaced = "editor.monospaced"
    static let previewHardBreaks = "editor.hardBreaks"
    static let articleMode = "reader.articleMode"
    static let readerFontSize = "reader.fontSize"
    static let refreshMinutes = "reader.refreshMinutes"
    static let markReadOnOpen = "reader.markReadOnOpen"
    static let showBadges = "reader.showBadges"
}

enum AppAppearance: String, CaseIterable {
    case system, light, dark

    var title: String { rawValue.capitalized }

    @MainActor func apply() {
        switch self {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

/// The app's Settings window (⌘,).
struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }
            EditorSettings().tabItem { Label("Editor", systemImage: "square.and.pencil") }
            ReaderSettings().tabItem { Label("Feeds", systemImage: "dot.radiowaves.up.forward") }
            AccountSettings().tabItem { Label("Account", systemImage: "person.crop.circle") }
        }
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Where the app opens at launch.
enum StartSection: String, CaseIterable {
    case feeds, posts, drafts

    var title: String {
        switch self {
        case .feeds: return "All Feeds"
        case .posts: return "All Posts"
        case .drafts: return "Drafts"
        }
    }

    var item: SidebarItem {
        switch self {
        case .feeds: return .reader(nil)
        case .posts: return .posts(nil)
        case .drafts: return .posts(.draft)
        }
    }
}

private struct GeneralSettings: View {
    @AppStorage(Prefs.appearance) private var appearance: AppAppearance = .system
    @AppStorage(Prefs.startSection) private var startSection: StartSection = .posts
    @AppStorage(Prefs.linksInBackground) private var linksInBackground = false
    @AppStorage(Prefs.checkForUpdates) private var checkForUpdates = true

    var body: some View {
        Form {
            Picker("Appearance", selection: $appearance) {
                ForEach(AppAppearance.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .onChange(of: appearance) { appearance.apply() }
            Picker("Open at launch", selection: $startSection) {
                ForEach(StartSection.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Toggle("Open links from articles and previews in the background", isOn: $linksInBackground)
            Toggle(isOn: $checkForUpdates) {
                Text("Check for updates automatically")
                Text("Asks GitHub once a day if there is a newer version.")
            }
        }
        .formStyle(.grouped)
    }
}

private struct EditorSettings: View {
    @AppStorage(Prefs.editorLayout) private var layout: PostEditorView.Layout = .split
    @AppStorage(Prefs.editorFontSize) private var fontSize: Double = 14
    @AppStorage(Prefs.editorMonospaced) private var monospaced = true
    @AppStorage(Prefs.previewHardBreaks) private var hardBreaks = true
    @Environment(AppModel.self) private var model
    @State private var confirmClear = false

    var body: some View {
        Form {
            Picker("Default layout", selection: $layout) {
                ForEach(PostEditorView.Layout.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            LabeledContent("Font size") {
                HStack {
                    Slider(value: $fontSize, in: 11...24, step: 1)
                    Text("\(Int(fontSize)) pt").monospacedDigit().frame(width: 44, alignment: .trailing)
                }
            }
            Toggle("Monospaced font", isOn: $monospaced)
            Toggle("Single line breaks start a new line in the preview", isOn: $hardBreaks)
            Section("Local drafts") {
                let drafts = model.drafts
                LabeledContent("Unsaved edits kept on this Mac") {
                    Text(
                        drafts.items.isEmpty
                            ? "None"
                            : "\(drafts.items.count) · \(ByteCountFormatter.string(fromByteCount: Int64(drafts.byteCount), countStyle: .file))"
                    )
                }
                HStack {
                    Button("Show in Finder") { if let folder = drafts.folder { NSWorkspace.shared.activateFileViewerSelecting([folder]) } }
                        .disabled(drafts.folder == nil)
                    Spacer()
                    Button("Clear All…", role: .destructive) { confirmClear = true }
                        .disabled(drafts.items.isEmpty)
                }
                Text(
                    "Edits you haven't saved to Bear are stored here and removed once saved. Drafts older than 30 days are removed automatically."
                )
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Delete all local drafts?", isPresented: $confirmClear) {
            Button("Delete \(model.drafts.items.count) Draft\(model.drafts.items.count == 1 ? "" : "s")", role: .destructive) {
                model.drafts.clearAll()
            }
        } message: {
            Text("Unsaved edits and posts that were never saved to Bear are lost. Posts already on Bear are not touched.")
        }
    }
}

private struct ReaderSettings: View {
    @Environment(FeedStore.self) private var feeds
    @AppStorage(Prefs.articleMode) private var articleMode: ArticleMode = .reader
    @AppStorage(Prefs.readerFontSize) private var readerFontSize: Double = 16
    @AppStorage(Prefs.refreshMinutes) private var refreshMinutes = 30
    @AppStorage(Prefs.markReadOnOpen) private var markReadOnOpen = true
    @AppStorage(Prefs.showBadges) private var showBadges = true
    @State private var confirmClear = false

    var body: some View {
        Form {
            Section("Reading") {
                Picker("Open articles in", selection: $articleMode) {
                    Text("Reader view").tag(ArticleMode.reader)
                    Text("Original page (blog theme)").tag(ArticleMode.original)
                }
                LabeledContent("Reader text size") {
                    HStack {
                        Slider(value: $readerFontSize, in: 13...24, step: 1)
                        Text("\(Int(readerFontSize)) pt").monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                }
                Toggle("Mark articles as read when opened", isOn: $markReadOnOpen)
                Toggle("Show unread counts in the sidebar", isOn: $showBadges)
            }
            Section("Updating") {
                Picker("Check for new articles", selection: $refreshMinutes) {
                    Text("Manually").tag(0)
                    Text("Every 15 minutes").tag(15)
                    Text("Every 30 minutes").tag(30)
                    Text("Every hour").tag(60)
                    Text("Every 3 hours").tag(180)
                }
            }
            Section("Subscriptions") {
                LabeledContent("Feeds", value: "\(feeds.subscriptions.count)")
                LabeledContent("Cached articles", value: "\(feeds.entries.count)")
                HStack {
                    Button("Mark All as Read") { feeds.markAllRead() }
                    Button("Forget Read History…") { confirmClear = true }
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Mark every article as unread?", isPresented: $confirmClear) {
            Button("Forget Read History", role: .destructive) { feeds.clearReadHistory() }
        }
    }
}

private struct AccountSettings: View {
    @Environment(AppModel.self) private var model
    @State private var confirmSignOut = false

    var body: some View {
        if let client = model.client {
            Form {
                LabeledContent("Blog", value: "\(client.subdomain).bearblog.dev")
                LabeledContent("API", value: "bearblog.dev/\(client.subdomain)/api/v1/")
                LabeledContent("User-Agent", value: client.userAgent)
                HStack {
                    Button("Open Blog") { NSWorkspace.shared.open(client.blogURL) }
                    Button("Manage API Keys") {
                        NSWorkspace.shared.open(URL(string: "https://bearblog.dev/\(client.subdomain)/dashboard/settings/")!)
                    }
                    Spacer()
                    Button("Sign Out…", role: .destructive) { confirmSignOut = true }
                }
            }
            .formStyle(.grouped)
            .confirmationDialog("Sign out of \(client.subdomain)?", isPresented: $confirmSignOut) {
                Button("Sign Out", role: .destructive) { model.signOut() }
            } message: {
                Text("The API key is removed from your Keychain. Your feeds stay.")
            }
        } else {
            SignInView().frame(height: 380)
        }
    }
}

/// A search field that sits at the top of a list column.
struct FilterField: View {
    @Binding var text: String
    var prompt: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Clear filter")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 7))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        // Opaque so rows scrolling underneath don't show through.
        .background(Color(nsColor: .textBackgroundColor))
    }
}
