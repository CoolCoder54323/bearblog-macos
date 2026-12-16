import Foundation
import Testing

@MainActor
@Suite("BlogSettingsStore")
struct BlogSettingsStoreTests {
    private let settings = #"{"title": "Bear", "content": "Home", "nav": "[Home](/)"}"#

    private func client(_ server: StubServer) throws -> BearClient {
        try BearClient(subdomain: "bear", apiKey: "key", session: server.session)
    }

    @Test func savesOnlyWhatChanged() async throws {
        let server = StubServer(settings)
        let store = BlogSettingsStore()
        await store.show(client: try client(server))
        #expect(store.fields.title == "Bear")
        #expect(!store.isDirty)

        store.fields.title = "Panda"
        await store.save()
        #expect(server.requests.last?.json as? [String: String] == ["title": "Panda"])
        #expect(!store.isDirty)
        #expect(store.savedNote)
        #expect(!store.saving) // the note must not keep Save disabled
    }

    /// These edits used to count as saved although they were never sent.
    @Test func keepsWhatIsTypedDuringASave() async throws {
        let body = settings
        let server = StubServer { _, index in .init(body: body, delay: index == 0 ? 0 : 0.2) }
        let store = BlogSettingsStore()
        await store.show(client: try client(server))

        store.fields.content = "A"
        let save = Task { await store.save() }
        while server.requests.count < 2 { await Task.yield() }
        store.fields.content = "A and more"
        await save.value

        #expect(store.fields.content == "A and more")
        #expect(store.original.content == "A")
        #expect(store.isDirty)
    }

    /// Leaving quickly and coming back used to show blank fields, which could be saved over the home page.
    @Test func loadsAgainAfterACancelledLoad() async throws {
        let body = settings
        let server = StubServer { _, index in .init(body: body, delay: index == 0 ? 5 : 0) }
        let store = BlogSettingsStore()
        let client = try client(server)

        let first = Task { await store.show(client: client) }
        while server.requests.isEmpty { await Task.yield() }
        first.cancel()
        await store.show(client: client)
        await first.value

        #expect(store.loaded)
        #expect(!store.loading)
        #expect(store.error == nil)
        #expect(store.fields.content == "Home")
        await store.show(client: client)
        #expect(server.requests.count == 2)
    }

    @Test func savesNothingUntilLoaded() async throws {
        let body = settings
        let server = StubServer { _, index in index == 0 ? .init(status: 500) : .init(body: body) }
        let store = BlogSettingsStore()
        await store.show(client: try client(server))
        #expect(store.error != nil)
        store.fields.content = "Oops"
        await store.save()
        #expect(server.requests.count == 1)

        await store.load()
        #expect(store.loaded)
        #expect(store.fields.content == "Home")
    }

    @Test func showsFailedSavesAndKeepsTheEdit() async throws {
        let body = settings
        let server = StubServer { _, index in index == 0 ? .init(body: body) : .init(status: 401) }
        let store = BlogSettingsStore()
        await store.show(client: try client(server))
        store.fields.nav = "x"
        await store.save()
        #expect(store.error == "The API key is missing or wrong.")
        #expect(store.isDirty)
    }

    @Test func resetIgnoresRepliesOnTheirWay() async throws {
        let server = StubServer { [settings] _, _ in .init(body: settings, delay: 0.2) }
        let store = BlogSettingsStore()
        let client = try client(server)
        let load = Task { await store.show(client: client) }
        while server.requests.isEmpty { await Task.yield() }
        store.reset()
        await load.value
        #expect(!store.loaded)
        #expect(store.fields == BlogFields())
    }
}
