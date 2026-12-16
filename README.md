# Bear Blog for macOS

A native Mac app for [Bear Blog](https://bearblog.dev): write and manage your posts, pages, media and
blog settings, and read the blogs you follow, all in one window.

> [!IMPORTANT]
> This is **not** an official Bear Blog app. It's an independent project that isn't made, endorsed or supported by
> Bear Blog. Please [report problems here](../../issues), not to Bear.

Built with SwiftUI. It talks to the official [Bear Blog API](https://docs.bearblog.dev/api/) and has no
other dependencies.

![Editing a post: the Markdown editor next to a live preview, with the post kept as a local draft](docs/images/editor.png)

![The feed reader, showing Bear Blog's trending posts](docs/images/reader.png)

## Download

1. Get the latest **`.dmg`** from the [Releases](../../releases/latest) page.
2. Open it and drag **Bear Blog** to **Applications**.
3. The app isn't signed with an Apple Developer ID, so macOS blocks the first launch. Allow it once:
   **System Settings → Privacy & Security → Open Anyway**, or run
   `xattr -dr com.apple.quarantine "/Applications/Bear Blog.app"`.

Needs macOS 14 or later. Runs on Apple silicon and Intel.

## Getting started

1. In your Bear dashboard, go to **Settings → API** and generate a key (upgraded blogs only).
2. Open the app and sign in with your Bear **subdomain** (even if you use a custom domain) and the key.
   The key is stored in your macOS Keychain.

You can use the feed reader without signing in.

## Features

**Writing**
- Posts and pages: list by all, drafts, published or scheduled; filter; create, edit, publish, unpublish,
  schedule and delete.
- Markdown editor with Edit, Split and Preview layouts, a live preview, ⌘S to save and ⇧⌘P to publish.
- Every post field in the inspector (slug, tags, date, description, meta image, alias, canonical URL,
  class name, language), with a short explanation on hover. Saves send only what you changed.
- Word count and an estimated reading time while you write.
- **Never lose work:** unsaved edits are kept on your Mac and restored when you come back, and posts you
  haven't saved yet show up in the list as local drafts.
- Draft preview links you can share, and drag and drop files to upload and insert them.

**Media and settings**
- Media library: grid view, filter by type, upload (button, ⌘U or drag and drop), copy URL or Markdown, delete.
- Blog settings: title, author, description, favicon, date format, home page, navigation, custom CSS and robots.txt.

**Reader**
- Subscribe to any RSS or Atom feed, or just a blog address (the feed is found for you). Your own blog is
  subscribed automatically.
- Read articles in a clean **Reader** view or the post's own page in **Original** view, with JavaScript off.
- Tracks read state, shows unread badges and refreshes in the background.

**Updates**
- Asks GitHub once a day if there is a newer version and shows a link to it. You can turn this off in Settings,
  or check yourself with **Bear Blog → Check for Updates…**.

**Preferences (⌘,)**: appearance, startup section, editor layout and fonts, reader behavior, local drafts, account.

## Build from source

You only need the Xcode command line tools: no Xcode project, no SwiftPM.

```sh
make run
```

Run `make` to see the other commands, such as `make test` and `make check`.

See [BUILD.md](BUILD.md) for release builds, packaging, signing and notarization, and
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for how the code is organized.

## Contributing

Issues and pull requests are welcome. Run `make check` before opening a PR; CI runs the same checks
(see [BUILD.md](BUILD.md#tests-and-quality-gates)).

## License

[MIT](LICENSE)
