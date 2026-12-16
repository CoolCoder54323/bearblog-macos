import Foundation
import Observation

/// Loads, edits and saves one post, and keeps unsaved edits in `DraftStore`.
@MainActor
@Observable
final class PostEditorStore {
    enum RestoreNote { case restored, outdated }

    /// nil until the post exists on Bear.
    private(set) var uid: String?
    private(set) var post: Post?
    var draft: PostDraft
    private(set) var loading = false
    /// Nothing may be edited or saved before this: saving over a post that never loaded would replace it.
    private(set) var loaded = false
    private(set) var saving = false
    var error: String?
    var restoreNote: RestoreNote?

    private let client: BearClient
    private let drafts: DraftStore
    /// Where unsaved edits are kept: the post's uid, or `new-<UUID>` for a post not on Bear yet.
    private var draftKey: String
    private let defaultIsPage: Bool
    /// What Bear has. nil for a new post.
    private var original: PostDraft?
    private var baseModified: Date?
    private var lastPersisted = Date.distantPast

    init(client: BearClient, drafts: DraftStore, uid: String?, draftKey: String, isPage: Bool) {
        self.client = client
        self.drafts = drafts
        self.uid = uid
        self.draftKey = draftKey
        defaultIsPage = isPage
        draft = PostDraft(isPage: isPage)
    }

    var isDirty: Bool {
        guard let original else { return !draft.title.isEmpty || !draft.content.isEmpty }
        return !draft.matches(original)
    }

    /// Bear's API has no way to take a date off a post again.
    var canRemoveDate: Bool { original?.hasDate != true }

    /// Why unsaved edits aren't being kept on this Mac, if that's the case.
    var keepError: String? { drafts.writeError }

    /// Whether there are edits on this Mac that can't be shown because the post didn't load.
    var hasStoredEdits: Bool { drafts.draft(for: draftKey) != nil }

    func load() async {
        guard !loaded else { return }
        guard let uid else {
            if let stored = drafts.draft(for: draftKey) {
                draft = stored.draft
                restoreNote = .restored
            }
            loaded = true
            return
        }
        loading = true
        error = nil
        defer { loading = false }
        do {
            let fetched = try await client.post(uid: uid)
            let fromServer = PostDraft(fetched)
            post = fetched
            original = fromServer
            baseModified = fetched.lastModified
            draft = fromServer
            if let stored = drafts.draft(for: draftKey) {
                let isContinued = drafts.takeContinued(key: draftKey)
                if stored.draft.matches(fromServer) {
                    drafts.remove(key: draftKey)
                } else {
                    draft = stored.draft
                    let changedElsewhere = (fetched.lastModified ?? .distantPast) > (stored.base ?? .distantPast)
                    restoreNote = changedElsewhere ? .outdated : (isContinued ? nil : .restored)
                    baseModified = stored.base
                }
            }
            loaded = true
        } catch is CancellationError {
            // The view went away; opening the post again loads it.
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Keeps the draft shortly after typing stops, and every few seconds while it goes on.
    /// Call it on every change; the caller cancels the previous call.
    func autosave(pause: Duration = .seconds(1), atLeastEvery interval: TimeInterval = 5) async {
        if Date().timeIntervalSince(lastPersisted) < interval {
            try? await Task.sleep(for: pause)
            if Task.isCancelled { return }
        }
        persist()
    }

    /// Writes the draft to disk while it differs from what Bear has; removes the file when it doesn't.
    func persist() {
        guard loaded else { return }
        lastPersisted = Date()
        if isDirty {
            drafts.save(key: draftKey, draft: draft, base: baseModified)
        } else {
            drafts.remove(key: draftKey)
        }
    }

    /// Goes back to what Bear has.
    func discardEdits() {
        draft = original ?? PostDraft(isPage: defaultIsPage)
        baseModified = post?.lastModified
        restoreNote = nil
        drafts.remove(key: draftKey)
    }

    /// Sends the draft to Bear and returns the saved post, or nil if that failed.
    /// Anything typed while the request runs stays in the editor as an unsaved edit.
    @discardableResult
    func save(publish: Bool? = nil) async -> Post? {
        guard loaded, !saving else { return nil }
        saving = true
        error = nil
        defer { saving = false }
        let before = draft
        var sent = before
        if let publish { sent.publish = publish }
        do {
            var result: Post
            if let uid {
                result = try await client.updatePost(uid: uid, sent.input(comparedTo: original))
            } else {
                result = try await client.createPost(sent.input(comparedTo: nil))
            }
            if result.content == nil { result.content = sent.content }
            let isNew = uid == nil
            if isNew {
                // It's on Bear now: later saves must update it, and later edits belong to its uid.
                drafts.discard(key: draftKey)
                draftKey = result.uid
                uid = result.uid
            }
            let saved = PostDraft(result)
            post = result
            original = saved
            baseModified = result.lastModified
            restoreNote = nil
            draft = draft.rebased(from: before, onto: saved)
            persist()
            if isNew, isDirty { drafts.markContinued(key: draftKey) }
            return result
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    /// Deletes the post from Bear and returns whether that worked.
    func delete() async -> Bool {
        guard let uid else { return false }
        do {
            try await client.deletePost(uid: uid)
            drafts.discard(key: draftKey)
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    /// Adds a line at the end of the post.
    func insert(_ snippet: String) {
        if !draft.content.isEmpty && !draft.content.hasSuffix("\n") { draft.content += "\n" }
        draft.content += snippet + "\n"
    }

    func upload(_ file: URL) async {
        do {
            insert(try await client.uploadMedia(fileURL: file).markdown)
        } catch {
            self.error = error.localizedDescription
        }
    }
}
