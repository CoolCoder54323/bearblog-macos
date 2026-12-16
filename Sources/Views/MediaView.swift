import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Loads and uploads media. One instance backs the Media section; the editor's picker makes its own.
@MainActor
@Observable
final class MediaLibrary {
    private(set) var client: BearClient?
    var files: [MediaFile] = []
    var nextPage: Int?
    var total: Int?
    var type: MediaType?
    var selection: MediaFile.ID?
    var loading = false
    var uploading = 0
    var error: String?

    init(client: BearClient? = nil) { self.client = client }

    var selected: MediaFile? { files.first { $0.id == selection } }

    func show(client: BearClient) async {
        if self.client !== client {
            self.client = client
            files = []
            selection = nil
        }
        if files.isEmpty { await reload() }
    }

    func reset() {
        client = nil
        files = []
        selection = nil
        nextPage = nil
        total = nil
    }

    func reload() async {
        guard let client else { return }
        loading = true
        error = nil
        defer { loading = false }
        do {
            let page = try await client.listMedia(page: 1, type: type)
            files = page.media
            nextPage = page.nextPage
            total = page.count
        } catch is CancellationError {
            // The view went away; it loads again when it comes back.
        } catch {
            self.error = error.localizedDescription
        }
    }

    func loadMore() async {
        guard let client, let next = nextPage, !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let page = try await client.listMedia(page: next, type: type)
            let known = Set(files.map(\.id))
            files += page.media.filter { !known.contains($0.id) }
            nextPage = page.nextPage
        } catch {
            self.error = error.localizedDescription
        }
    }

    @discardableResult
    func upload(_ urls: [URL], raw: Bool) async -> [MediaFile] {
        guard let client else { return [] }
        var uploaded: [MediaFile] = []
        for url in urls {
            uploading += 1
            defer { uploading -= 1 }
            do {
                let file = try await client.uploadMedia(fileURL: url, raw: raw)
                files.insert(file, at: 0)
                total = total.map { $0 + 1 }
                uploaded.append(file)
            } catch {
                self.error = "\(url.lastPathComponent): \(error.localizedDescription)"
            }
        }
        if let first = uploaded.first { selection = first.id }
        return uploaded
    }

    func delete(_ file: MediaFile) async {
        guard let client else { return }
        do {
            try await client.deleteMedia(id: file.id)
            files.removeAll { $0.id == file.id }
            total = total.map { $0 - 1 }
            if selection == file.id { selection = nil }
        } catch {
            self.error = error.localizedDescription
        }
    }

    static func chooseFiles() -> [URL] {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "Choose files to upload to Bear (10 MB max each)"
        return panel.runModal() == .OK ? panel.urls : []
    }
}

struct MediaGridColumn: View {
    let client: BearClient
    @Environment(AppModel.self) private var model
    @AppStorage("media.keepOriginal") private var keepOriginal = false
    @State private var pendingDelete: MediaFile?
    @State private var dropTargeted = false

    var body: some View {
        let library = model.media
        @Bindable var bindable = library
        ScrollView {
            if library.uploading > 0 {
                ProgressView("Uploading \(library.uploading) file(s)…").padding(.top)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 10)], spacing: 10) {
                ForEach(library.files) { file in
                    MediaTile(file: file, selected: file.id == library.selection)
                        .onTapGesture { library.selection = file.id }
                        .contextMenu { menu(for: file) }
                }
            }
            .padding(12)
            if library.nextPage != nil {
                Button(library.loading ? "Loading…" : "Load more") { Task { await library.loadMore() } }
                    .disabled(library.loading)
                    .padding(.bottom)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let error = library.error { ErrorBanner(message: error) { library.error = nil } }
        }
        .overlay {
            if library.files.isEmpty && library.loading {
                ProgressView()
            } else if library.files.isEmpty {
                ContentUnavailableView("No media", systemImage: "photo", description: Text("Drop files here or press ⌘U to upload."))
            }
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 12).stroke(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8]))
                    .padding(6)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            let raw = keepOriginal
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in await library.upload([url], raw: raw) }
                }
            }
            return true
        }
        .navigationTitle("Media")
        .navigationSubtitle(library.total.map { "\($0) files" } ?? "")
        .toolbar {
            ToolbarItemGroup {
                Menu {
                    Picker("Type", selection: $bindable.type) {
                        Text("All files").tag(MediaType?.none)
                        ForEach(MediaType.allCases, id: \.self) { Text($0.rawValue.capitalized).tag(MediaType?.some($0)) }
                    }
                    .pickerStyle(.inline)
                    Divider()
                    Toggle("Keep original size and format", isOn: $keepOriginal)
                } label: {
                    Label(
                        "Options",
                        systemImage: library.type == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                }
                .help("Filter by type and upload options")
                Button {
                    Task { await library.reload() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .keyboardShortcut("r")
                .help("Reload media (⌘R)")
                Button {
                    let urls = MediaLibrary.chooseFiles()
                    Task { await library.upload(urls, raw: keepOriginal) }
                } label: {
                    Label("Upload", systemImage: "square.and.arrow.up")
                }
                .keyboardShortcut("u")
                .help(keepOriginal ? "Upload files at original size (⌘U)" : "Upload files; images become 1200px WebP (⌘U)")
            }
        }
        .task { await library.show(client: client) }
        .onChange(of: library.type) { Task { await library.reload() } }
        .confirmationDialog(
            "Delete “\(pendingDelete?.name ?? "file")” for good?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
        ) {
            Button("Delete", role: .destructive) {
                if let file = pendingDelete { Task { await library.delete(file) } }
            }
        } message: {
            Text("Posts that use it will show a broken link.")
        }
    }

    @ViewBuilder private func menu(for file: MediaFile) -> some View {
        Button("Copy URL") { copy(file.url) }
        Button("Copy Markdown") { copy(file.markdown) }
        if let url = URL(string: file.url) { Button("Open in Browser") { NSWorkspace.shared.open(url) } }
        Divider()
        Button("Delete…", role: .destructive) { pendingDelete = file }
    }
}

struct MediaDetailColumn: View {
    @Environment(AppModel.self) private var model
    @State private var confirmDelete = false

    var body: some View {
        if let file = model.media.selected {
            Form {
                if file.isImage, let url = URL(string: file.url) {
                    Section {
                        AsyncImage(url: url) { image in
                            image.resizable().scaledToFit()
                        } placeholder: {
                            ProgressView()
                        }
                        .frame(maxWidth: .infinity, minHeight: 160, maxHeight: 420)
                    }
                }
                Section("File") {
                    LabeledContent("Name", value: file.name ?? "—")
                    LabeledContent("Type", value: file.type ?? "—")
                    if let created = file.createdAt { LabeledContent("Uploaded") { Text(created, format: .dateTime) } }
                    if let tags = file.tags, !tags.isEmpty { LabeledContent("Tags", value: tags.joined(separator: ", ")) }
                    LabeledContent("URL") { Text(file.url).textSelection(.enabled).lineLimit(2) }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(file.name ?? "File")
            .toolbar {
                ToolbarItemGroup {
                    Button {
                        copy(file.url)
                    } label: {
                        Label("Copy URL", systemImage: "link")
                    }
                    .help("Copy the file's URL")
                    Button {
                        copy(file.markdown)
                    } label: {
                        Label("Copy Markdown", systemImage: "text.badge.plus")
                    }
                    .help("Copy a Markdown snippet to paste into a post")
                    if let url = URL(string: file.url) {
                        Button {
                            NSWorkspace.shared.open(url)
                        } label: {
                            Label("Open in Browser", systemImage: "safari")
                        }
                        .help("Open the file in your browser")
                    }
                    Button(role: .destructive) {
                        confirmDelete = true
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .help("Delete this file for good")
                }
            }
            .confirmationDialog("Delete “\(file.name ?? "file")” for good?", isPresented: $confirmDelete) {
                Button("Delete", role: .destructive) { Task { await model.media.delete(file) } }
            } message: {
                Text("Posts that use it will show a broken link.")
            }
        } else {
            ContentUnavailableView("No file selected", systemImage: "photo")
        }
    }
}

struct MediaTile: View {
    let file: MediaFile
    var selected = false

    var body: some View {
        VStack(spacing: 4) {
            // The image goes in an overlay so its natural size can't widen the grid cell.
            RoundedRectangle(cornerRadius: 8).fill(.quaternary)
                .overlay {
                    if file.isImage, let url = URL(string: file.url) {
                        AsyncImage(url: url) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            ProgressView().controlSize(.small)
                        }
                    } else {
                        Image(systemName: icon).font(.largeTitle).foregroundStyle(.secondary)
                    }
                }
                .frame(height: 90)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? Color.accentColor : .clear, lineWidth: 3))
            Text(file.name ?? file.url).font(.caption).lineLimit(1).truncationMode(.middle)
        }
        .contentShape(Rectangle())
        .help(file.name ?? file.url)
    }

    private var icon: String {
        switch file.type {
        case "video": return "film"
        case "audio": return "waveform"
        case "font": return "textformat"
        default: return "doc"
        }
    }
}

/// Compact picker used from the post editor: pick a file, or upload one, to insert its Markdown.
struct MediaPicker: View {
    @State private var library: MediaLibrary
    var onPick: (MediaFile) -> Void

    init(client: BearClient, onPick: @escaping (MediaFile) -> Void) {
        _library = State(initialValue: MediaLibrary(client: client))
        self.onPick = onPick
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Insert media").font(.headline)
                Spacer()
                if library.uploading > 0 { ProgressView().controlSize(.small) }
                Button("Upload…") {
                    let urls = MediaLibrary.chooseFiles()
                    Task {
                        let uploaded = await library.upload(urls, raw: false)
                        if let first = uploaded.first { onPick(first) }
                    }
                }
                .help("Upload a file and insert it")
            }
            .padding(10)
            Divider()
            ScrollView {
                if let error = library.error { Text(error).foregroundStyle(.red).font(.caption).padding() }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 8)], spacing: 8) {
                    ForEach(library.files) { file in
                        MediaTile(file: file).onTapGesture { onPick(file) }
                    }
                }
                .padding(10)
                if library.nextPage != nil {
                    Button("Load more") { Task { await library.loadMore() } }.padding(.bottom)
                }
            }
            .overlay { if library.loading && library.files.isEmpty { ProgressView() } }
        }
        .task { await library.reload() }
    }
}
