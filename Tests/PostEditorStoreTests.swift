import Foundation
import Testing

@MainActor
@Suite("PostEditorStore")
struct PostEditorStoreTests {
    private let folder: TemporaryFolder
    private let drafts: DraftStore

    init() throws {
        folder = try TemporaryFolder()
        drafts = DraftStore(root: folder.url)
        drafts.open(subdomain: "bear")
    }

    private func editor(_ server: StubServer, uid: String? = "a", key: String = "a") throws -> PostEditorStore {
        let client = try BearClient(subdomain: "bear", apiKey: "key", session: server.session)
        return PostEditorStore(client: client, drafts: drafts, uid: uid, draftKey: key, isPage: false)
    }

    private func json(_ content: String, title: String = "T", publish: Bool = false, modified: String = "2026-01-01T10:00:00Z") -> String {
        """
        {"uid": "a", "title": "\(title)", "content": "\(content)", "publish": \(publish), "tags": ["x"],
         "last_modified": "\(modified)"}
        """
    }

    // MARK: Loading

    /// Saving an editor that never loaded used to replace the live post, unpublish it and clear its tags.
    @Test func aPostThatFailedToLoadCannotBeSaved() async throws {
        let body = json("Body")
        let server = StubServer { _, index in index == 0 ? .init(status: 500) : .init(body: body) }
        drafts.save(key: "a", draft: PostDraft(isPage: true), base: nil)
        let editor = try editor(server)
        await editor.load()
        #expect(!editor.loaded)
        #expect(editor.error != nil)
        #expect(editor.hasStoredEdits)

        editor.draft.title = "Oops"
        #expect(await editor.save() == nil)
        editor.persist()
        #expect(server.requests.count == 1)
        #expect(drafts.draft(for: "a")?.draft.title.isEmpty == true)

        drafts.remove(key: "a")
        await editor.load()
        #expect(editor.loaded)
        #expect(editor.error == nil)
        #expect(editor.draft.content == "Body")
    }

    @Test func leavingWhileLoadingIsNotAnError() async throws {
        let server = StubServer { _, _ in .init(delay: 5) }
        let editor = try editor(server)
        let load = Task { await editor.load() }
        while server.requests.isEmpty { await Task.yield() }
        load.cancel()
        await load.value
        #expect(editor.error == nil)
        #expect(!editor.loaded)
    }

    @Test(arguments: [("2026-01-01T10:00:00Z", PostEditorStore.RestoreNote.restored), ("2025-12-01T10:00:00Z", .outdated)])
    func restoresUnsavedEdits(base: String, note: PostEditorStore.RestoreNote) async throws {
        var stored = PostDraft(try decodePost(json("Body")))
        stored.content = "Edited"
        drafts.save(key: "a", draft: stored, base: try date(base))

        let editor = try editor(StubServer(json("Body")))
        await editor.load()
        #expect(editor.draft.content == "Edited")
        #expect(editor.restoreNote == note)
        #expect(editor.isDirty)

        editor.discardEdits()
        #expect(editor.draft.content == "Body")
        #expect(editor.restoreNote == nil)
        #expect(drafts.items.isEmpty)
    }

    // MARK: Saving

    /// The reply used to replace the editor's text, losing what was typed since.
    @Test func keepsWhatIsTypedDuringASave() async throws {
        let loaded = json("Body")
        let saved = json("Body first", publish: true, modified: "2026-01-02T10:00:00Z")
        let server = StubServer { _, index in index == 0 ? .init(body: loaded) : .init(body: saved, delay: 0.2) }
        let editor = try editor(server)
        await editor.load()

        editor.draft.content = "Body first"
        let save = Task { await editor.save(publish: true) }
        while server.requests.count < 2 { await Task.yield() }
        editor.draft.content = "Body first SECOND"
        #expect(await editor.save() == nil) // one save at a time
        #expect(await save.value?.uid == "a")

        #expect(editor.draft.content == "Body first SECOND")
        #expect(editor.draft.publish) // the save's own change isn't undone
        #expect(editor.isDirty)
        let stored = try #require(drafts.draft(for: "a"))
        #expect(stored.draft.content == "Body first SECOND")
        #expect(stored.base == (try date("2026-01-02T10:00:00Z")))

        await editor.save()
        #expect(server.requests.last?.json as? [String: String] == ["content": "Body first SECOND"])
    }

    @Test func savingRemovesTheLocalDraft() async throws {
        let before = json("Body")
        let after = json("New")
        let server = StubServer { _, index in .init(body: index == 0 ? before : after) }
        let editor = try editor(server)
        await editor.load()
        editor.draft.content = "New"
        editor.persist()
        #expect(drafts.items.count == 1)
        await editor.save()
        #expect(!editor.isDirty)
        #expect(drafts.items.isEmpty)
    }

    @Test func aFailedSaveKeepsTheEdit() async throws {
        let body = json("Body")
        let server = StubServer { _, index in index == 0 ? .init(body: body) : .init(status: 401) }
        let editor = try editor(server)
        await editor.load()
        editor.draft.content = "New"
        #expect(await editor.save() == nil)
        #expect(editor.error == "The API key is missing or wrong.")
        #expect(editor.draft.content == "New")
        #expect(editor.isDirty)
        #expect(!editor.saving)
    }

    /// A new post changes key when it reaches Bear, and what was typed meanwhile has to move along.
    @Test func newPostsKeepEditsMadeDuringTheFirstSave() async throws {
        let body = json("One")
        let server = StubServer { _, _ in .init(body: body, delay: 0.2) }
        let editor = try editor(server, uid: nil, key: "new-1")
        await editor.load()
        editor.draft.title = "T"
        editor.draft.content = "One"
        editor.persist()
        let save = Task { await editor.save() }
        while server.requests.isEmpty { await Task.yield() }
        editor.draft.content = "One two"
        _ = await save.value

        #expect(editor.uid == "a")
        #expect(drafts.draft(for: "new-1") == nil)
        #expect(drafts.draft(for: "a")?.draft.content == "One two")

        await editor.save()
        #expect(server.requests.map(\.request.httpMethod) == ["POST", "PATCH"]) // not a second post
    }

    // MARK: Discarding and deleting

    /// The editor writes its draft as it closes, which used to bring a discarded one back.
    @Test func aDiscardedDraftStaysGone() async throws {
        let editor = try editor(StubServer(), uid: nil, key: "new-1")
        await editor.load()
        editor.draft.title = "Local"
        editor.persist()
        #expect(drafts.newPosts.count == 1)
        drafts.discard(key: "new-1")
        editor.persist()
        #expect(drafts.items.isEmpty)
        #expect(folder.files(in: "bear").isEmpty)
    }

    @Test func deletingRemovesTheDraftForGood() async throws {
        let body = json("Body")
        let server = StubServer { received, index in
            received.request.httpMethod == "DELETE" ? .init(status: index == 1 ? 500 : 204) : .init(body: body)
        }
        let editor = try editor(server)
        await editor.load()
        editor.draft.content = "New"
        editor.persist()
        #expect(await editor.delete() == false)
        #expect(editor.error != nil)
        #expect(drafts.items.count == 1)
        #expect(await editor.delete())
        editor.persist()
        #expect(drafts.items.isEmpty)
    }

    // MARK: Inserting

    @Test func insertsOnItsOwnLine() async throws {
        let editor = try editor(StubServer(), uid: nil, key: "new-1")
        await editor.load()
        editor.insert("![](a)")
        editor.draft.content += "text"
        editor.insert("![](b)")
        #expect(editor.draft.content == "![](a)\ntext\n![](b)\n")
        await editor.upload(folder.url.appendingPathComponent("missing.png"))
        #expect(editor.error != nil)
    }

    @Test func rebasingKeepsOnlyNewEdits() throws {
        var before = PostDraft(try decodePost(json("Body")))
        before.slug = "typed"
        var saved = before
        saved.slug = "from-bear"
        var now = before
        now.tags = "y"
        now.hasDate = true
        now.publishedDate = try date("2030-01-01T00:00:00Z")
        let result = now.rebased(from: before, onto: saved)
        #expect(result.slug == "from-bear")
        #expect(result.tags == "y")
        #expect(result.hasDate)
        #expect(result.publishedDate == now.publishedDate)
    }

    /// The editor is replaced when a new post gets its uid; the next one shouldn't announce a restore.
    @Test func continuingAfterTheFirstSaveShowsNoRestoreNote() async throws {
        let body = json("One")
        let server = StubServer { _, index in .init(body: body, delay: index == 0 ? 0.2 : 0) }
        let first = try editor(server, uid: nil, key: "new-1")
        await first.load()
        first.draft.title = "T"
        first.draft.content = "One"
        let save = Task { await first.save() }
        while server.requests.isEmpty { await Task.yield() }
        first.draft.content = "One two"
        _ = await save.value

        let next = try editor(server)
        await next.load()
        #expect(next.draft.content == "One two")
        #expect(next.restoreNote == nil)
        let later = try editor(server)
        await later.load()
        #expect(later.restoreNote == .restored)
    }

    @Test func aDraftWithoutADateIsNotEdited() async throws {
        let body = json("Body")
        var stored = PostDraft(try decodePost(body))
        stored.publishedDate = try date("2020-01-01T00:00:00Z")
        drafts.save(key: "a", draft: stored, base: nil)
        let editor = try editor(StubServer(body))
        await editor.load()
        #expect(drafts.items.isEmpty)
        #expect(editor.restoreNote == nil)
        #expect(editor.canRemoveDate)
        editor.draft.hasDate = true
        #expect(editor.isDirty)
    }

    /// Bear can't remove a date, so the switch used to do nothing.
    @Test func aDateOnBearCannotBeRemoved() async throws {
        let editor = try editor(StubServer(#"{"uid": "a", "title": "T", "publish": true, "published_date": "2999-01-01T00:00:00Z"}"#))
        await editor.load()
        #expect(!editor.canRemoveDate)
    }

    @Test func autosavesWhileTypingGoesOn() async throws {
        let editor = try editor(StubServer(), uid: nil, key: "new-1")
        await editor.load()
        editor.draft.title = "A"
        await editor.autosave() // the first change is kept at once
        #expect(drafts.draft(for: "new-1")?.draft.title == "A")

        editor.draft.title = "AB"
        let replaced = Task { await editor.autosave(pause: .seconds(30)) }
        await Task.yield()
        replaced.cancel()
        await replaced.value
        #expect(drafts.draft(for: "new-1")?.draft.title == "A")
        await editor.autosave(pause: .zero)
        #expect(drafts.draft(for: "new-1")?.draft.title == "AB")
        editor.draft.title = "ABC"
        await editor.autosave(pause: .seconds(30), atLeastEvery: 0)
        #expect(drafts.draft(for: "new-1")?.draft.title == "ABC")
    }

    @Test func saysWhenEditsCannotBeKept() async throws {
        let editor = try editor(StubServer(), uid: nil, key: "new-1")
        await editor.load()
        editor.draft.title = "A"
        try FileManager.default.removeItem(at: folder.url)
        editor.persist()
        #expect(editor.keepError != nil)
        try FileManager.default.createDirectory(at: folder.url.appendingPathComponent("bear"), withIntermediateDirectories: true)
        editor.persist()
        #expect(editor.keepError == nil)
    }
}
