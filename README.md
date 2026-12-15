# Bear Blog for macOS

A native SwiftUI Mac app for the [Bear Blog API](https://docs.bearblog.dev/api/),
with a built-in RSS/Atom reader. It builds with `swiftc` alone: no `.xcodeproj`, no SwiftPM.

## Build

Needs the Xcode command line tools (`xcode-select --install`) and macOS 14+.

```sh
./build.sh           # debug build  -> build/Bear Blog.app
./build.sh run       # build and launch
./build.sh release   # optimized universal binary (arm64 + x86_64)
./build.sh clean
```

The script compiles every file in `Sources/` with one `swiftc` call, writes `Info.plist`,
copies `Resources/` into the bundle and ad-hoc signs it.

The app icon is Bear's text logo ʕ•ᴥ•ʔ on a light rounded tile. To regenerate `Resources/AppIcon.icns`:

```sh
xcrun swift Tools/make-icon.swift         # ʕ•ᴥ•ʔ
xcrun swift Tools/make-icon.swift --svg   # the bear head from Resources/icon-source.svg (bearblog.dev's favicon)
```

## Install on another Mac

```sh
./build.sh dist   # -> build/dist/Bear Blog-1.0.dmg and Bear Blog-1.0.zip (universal: Apple silicon + Intel)
```

Copy the DMG to the other Mac, open it and drag **Bear Blog** to **Applications**. Needs macOS 14 or later.

The build is signed ad hoc, not with an Apple Developer ID, so the first launch on another Mac is blocked
("Apple could not verify…"). Allow it once, either way:

- System Settings → Privacy & Security → scroll down → **Open Anyway**, or
- `xattr -dr com.apple.quarantine "/Applications/Bear Blog.app"`

To ship it to other people without that step you need a paid Apple Developer account, then:

```sh
xcrun notarytool store-credentials bearblog   # once: Apple ID, team ID, app-specific password
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" NOTARY_PROFILE=bearblog ./build.sh dist
```

## Use

1. In your Bear dashboard → Settings → API, generate a key (upgraded blogs only).
2. Sign in with your Bear **subdomain** (even if you use a custom domain) and the key.
   The key goes in the macOS Keychain.

Every API request sends a `User-Agent` (`BearBlogMac/1.0 (<subdomain>Bot)`), as Bear requires.

## Features

- **Posts and pages**: list by all / drafts / published / scheduled, filter, paginate. Create, edit,
  publish/unpublish, schedule (future date + publish) and delete. The inspector covers every field:
  slug, tags, date, page, discoverable, alias, canonical URL, meta description and image, class name, lang.
  Saves send only the fields you changed (PATCH).
- **Editor**: Markdown with Edit / Split / Preview layouts (markdown-it running in JavaScriptCore),
  ⌘S save, ⇧⌘P publish, copy draft preview links (`?token=`), drop files on the editor to upload and insert.
- **Media**: grid of your files, filter by type, upload with the button, ⌘U or drag and drop,
  optionally keep the original size ("raw"), copy URL or Markdown, delete.
- **Blog settings**: title, author, description, meta image, favicon, date format, home page
  (with preview), nav, custom CSS, robots.txt.
- **Feeds**: your own blog's feed is subscribed automatically. Add any RSS/Atom feed or a plain blog
  address (it finds the feed for you). Read state is tracked. Articles open in **Reader** view (the feed's
  HTML in a clean style) or **Original** view (the post's real page with its blog's theme), with JavaScript
  off in both. Works without signing in.

- **Settings (⌘,)**: appearance, section to open at launch, open links in the background; editor
  default layout, font size, monospaced font, line-break handling in the preview; reader default view
  (Reader/Original), text size, auto-refresh interval, mark-read-on-open, unread badges; account info and sign out.

## Debug snapshots

Debug builds can render their own windows to PNG (no Screen Recording permission needed):

```sh
BEARBLOG_SNAPSHOT=/tmp/shot.png "build/Bear Blog.app/Contents/MacOS/BearBlog"
BEARBLOG_SNAPSHOT_SETTINGS=1 BEARBLOG_SNAPSHOT=/tmp/shot.png "build/Bear Blog.app/Contents/MacOS/BearBlog"  # + Settings window as shot-1.png
```

Glass and blur effects don't show up in these images, but layout does.

## Layout

```
build.sh               the whole build
Sources/API/           BearClient (posts, blog, media), models, errors
Sources/Feeds/         RSS/Atom parser, feed discovery
Sources/App/           app entry, state, Keychain, feed store, Markdown renderer, HTML view
Sources/Views/         sign-in, posts, editor, media, settings, reader
Resources/markdown.js  bundled markdown-it (see ../bearblog_app/Tools/markdown to rebuild)
```

## Notes

- The app is ad-hoc signed, so its signature changes on every build. macOS may ask once
  per build before letting the app read its Keychain item. Choose "Always Allow".
- Rate limits: 60 requests a minute and 100 uploads a day. On a `429` the client waits out a short
  `Retry-After` once, then shows the error.
- Delete is permanent (Bear has no trash), so the app asks first.
