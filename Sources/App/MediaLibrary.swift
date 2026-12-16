import Foundation
import Observation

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

    /// Counts reloads, so a reply that arrives after a newer request started is ignored.
    private var generation = 0

    init(client: BearClient? = nil) { self.client = client }

    var selected: MediaFile? { files.first { $0.id == selection } }

    func show(client: BearClient) async {
        if self.client !== client {
            reset()
            self.client = client
        }
        if files.isEmpty { await reload() }
    }

    func reset() {
        generation += 1
        loading = false
        error = nil
        type = nil
        client = nil
        files = []
        selection = nil
        nextPage = nil
        total = nil
    }

    func reload() async {
        guard let client else { return }
        generation += 1
        let current = generation
        loading = true
        error = nil
        defer { if current == generation { loading = false } }
        do {
            let page = try await client.listMedia(page: 1, type: type)
            guard current == generation else { return }
            files = page.media
            nextPage = page.nextPage
            total = page.count
        } catch {
            guard current == generation, !(error is CancellationError) else { return }
            self.error = error.localizedDescription
        }
    }

    func loadMore() async {
        guard let client, let next = nextPage, !loading else { return }
        let current = generation
        loading = true
        defer { if current == generation { loading = false } }
        do {
            let page = try await client.listMedia(page: next, type: type)
            guard current == generation else { return }
            let known = Set(files.map(\.id))
            files += page.media.filter { !known.contains($0.id) }
            nextPage = page.nextPage
        } catch {
            guard current == generation, !(error is CancellationError) else { return }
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
                guard self.client === client else { return uploaded } // signed out meanwhile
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
}
