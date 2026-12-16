# Architecture

About 4,200 lines of Swift in `Sources/`, one module, compiled together by `build.sh`.

```
Sources/
  API/     BearClient (posts, blog settings, media), Codable models, PostDraft, errors
  Feeds/   RSS/Atom parser, feed discovery and fetching, feed models
  App/     app entry and window, AppModel, Keychain, the stores, UpdateChecker, LinkPolicy, Markdown renderer, HTML view
  Views/   sign-in, posts, editor, media, blog settings, app settings, reader
Resources/ markdown.js (bundled renderer), app icon
Tools/     icon generator, markdown.js build setup
```

## How the window works

`RootView` is a three-column `NavigationSplitView`: sidebar, list ("content") and detail. Each column owns its
toolbar items so they sit above the column they act on. `AppModel` holds the signed-in client and the stores
shared between a section's list and detail columns (`PostListStore`, `MediaLibrary`, `BlogSettingsStore`,
`DraftStore`). Each open post has its own `PostEditorStore`, which loads, saves and restores it.

## Bear API

- `BearClient` wraps `https://bearblog.dev/<subdomain>/api/v1/`. Every request sends
  `User-Agent: BearBlogMac/1.0 (<subdomain>Bot)`, which Bear requires.
- Saving a post sends only the changed fields (PATCH). A new post leaves empty fields out so Bear fills in defaults.
- A post's publish date can be changed but not removed: the API has no documented way to clear it.
- Rate limits are 60 requests a minute and 100 uploads a day. On a `429` the client waits out a short
  `Retry-After` once, then shows the error.
- Delete is permanent (Bear has no trash), so the app always asks first.
- The API key is stored in the macOS Keychain, the subdomain in `UserDefaults`.

## Local data

The app keeps no copy of your blog; posts, media and settings are fetched live. It stores:

| What | Where |
|---|---|
| API key | macOS Keychain |
| Preferences | `UserDefaults` |
| Feed subscriptions, cached articles, read state | `~/Library/Application Support/BearBlogMac/reader.json` |
| Unsaved post edits | `~/Library/Application Support/Bear Blog/Drafts/<subdomain>/<key>.json` |

### Local drafts

`DraftStore` writes one JSON file per unsaved edit, about a second after typing stops, every few
seconds while it goes on, and when you leave the post. A file exists only while the edit differs from what Bear has; saving or discarding removes it, and files
older than 30 days are deleted at launch. The key is the post's uid, or `new-<UUID>` for a post that was never
saved. Each file records the post's `lastModified` when editing began, so the editor can warn when the post
changed on Bear in the meantime. Settings → Editor shows how many drafts exist and can clear them.

### Not losing work

- Nothing can be edited or saved until it has loaded from Bear. This goes for posts and for blog settings.
- Text typed while a save is running stays in the editor as an unsaved edit.
- If `reader.json` can't be read, it's renamed to `reader-damaged-<time>.json` and the app says so. It is never
  overwritten.

## Markdown preview

`MarkdownRenderer` runs `Resources/markdown.js` (markdown-it) in JavaScriptCore and shows the result in a
`WKWebView` (`HTMLView`) with JavaScript disabled. The reader's "Original" view loads the post's real page the
same way. While you type, only the page's content is replaced, so the preview keeps its place. Bear's server-side template tags (for example `{{ posts }}`) are not rendered in previews.

## Links and web views

Feeds are untrusted, so `LinkPolicy` decides what they can do:

- Only `http`, `https` and `mailto` links leave the app. The feed parser drops any other article link.
- An article shown in the reader can't send its web view to another site, not even with a redirect in its HTML.
- Forms are never sent.
