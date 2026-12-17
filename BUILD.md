# Building Bear Blog for macOS

The app builds with `swiftc` alone, driven by [`build.sh`](build.sh). There is no Xcode project and no
SwiftPM manifest.

## Requirements

- macOS 14 or later
- The Xcode command line tools: `xcode-select --install`

Full Xcode isn't required. See [SDK selection](#sdk-selection).

## Commands

```sh
./build.sh           # debug build            -> build/Bear Blog.app
./build.sh run       # debug build, then launch
./build.sh release   # optimized, universal binary (arm64 + x86_64)
./build.sh dist      # release build packaged as build/dist/Bear-Blog-<version>.dmg and .zip, with SHA256SUMS
./build.sh clean     # remove build/
```

The script compiles every file in `Sources/` in one `swiftc` call, writes `Info.plist`, copies `Resources/`
into the bundle and signs it ad hoc.

The [`Makefile`](Makefile) has shortcuts for these and for the checks below: run `make` to list them, for example
`make run`, `make test` or `make fix`.

Set the version with an environment variable: `VERSION=1.2.0 ./build.sh dist`. Without it, the build is labeled from
git, for example `0.1.3-9-gabc1234` for 9 commits after v0.1.3, with `-dirty` added for uncommitted changes, or `dev`
if there are no tags. The app treats a labeled build as a development build: it shows the label in
**About Bear Blog** and doesn't announce updates. Run `git fetch --tags` if the label looks old.

## Tests and quality gates

```sh
./check.sh           # everything CI checks
./check.sh test      # just the tests and coverage
./check.sh fix       # reformat the code
```

| Check | Tool | Fails when |
|---|---|---|
| `format` | swift-format (ships with the command line tools) | a file isn't formatted |
| `lint` | [SwiftLint](https://github.com/realm/SwiftLint) | any rule in `.swiftlint.yml` is broken |
| `build` | swiftc | the compiler gives a warning |
| `deadcode` | [Periphery](https://github.com/peripheryapp/periphery) | code is never used |
| `test` | Swift Testing and llvm-cov | a test fails, or line coverage drops below 90% |

SwiftLint and Periphery are optional locally: if they aren't installed, `check.sh` skips them and CI still runs
them. Homebrew only installs SwiftLint with full Xcode; without it, use the `portable_swiftlint.zip` from its releases.

Tests live in `Tests/` and compile with `swiftc`, like the app. They use a fake server and temporary folders, so they
never touch the network, your blog or your saved data. Coverage counts the API, feeds, drafts and Markdown code. SwiftUI
views, the app entry point, `AppModel`, the Keychain and the web view aren't tested or counted; to cover another
file, add it to `TESTED` in `check.sh`.

## SDK selection

The newest macOS SDKs call SwiftUI's property wrappers (`@State`, `@Environment`…) through a compiler macro
plugin that only ships with full Xcode. With just the command line tools you get:

```
error: external macro implementation type 'SwiftUIMacros.StateMacro' could not be found
```

`build.sh` handles this: it tests the default SDK and, if it fails, uses the newest older SDK from
`/Library/Developer/CommandLineTools/SDKs` that compiles. To pick one yourself:

```sh
SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk ./build.sh
```

## Signing and distribution

Builds are signed **ad hoc**, so another Mac blocks the first launch ("Apple could not verify…"). Users allow
it once with **System Settings → Privacy & Security → Open Anyway**, or:

```sh
xattr -dr com.apple.quarantine "/Applications/Bear Blog.app"
```

Ad-hoc signatures change on every build, so macOS may ask once per build before the app can read its Keychain
item. Choose **Always Allow**.

To ship without that step you need a paid Apple Developer account:

```sh
xcrun notarytool store-credentials bearblog   # once: Apple ID, team ID, app-specific password
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" NOTARY_PROFILE=bearblog ./build.sh dist
```

## Releases (CI)

Two GitHub Actions workflows live in [`.github/workflows`](.github/workflows):

- **CI** (`ci.yml`) runs every check in `check.sh`, plus a release build, on each push to `main` and each pull request.
- **Release** (`release.yml`) runs when you push a tag starting with `v`. It runs the tests, builds the universal app, packages
  the DMG and zip, and publishes a GitHub release with both attached and generated release notes.

To publish a release:

```sh
git tag v1.2.0
git push origin v1.2.0
```

The tag name (minus the `v`) becomes the app version. Releases are ad-hoc signed unless you add signing to the
workflow.

## Regenerating assets

**App icon.** The icon is Bear's text logo ʕ•ᴥ•ʔ on a light rounded tile.

```sh
xcrun swift Tools/make-icon.swift         # text logo
xcrun swift Tools/make-icon.swift --svg   # the bear head from Resources/icon-source.svg
```

**Markdown renderer.** `Resources/markdown.js` is a bundle of markdown-it plus a few plugins, run inside the app
with JavaScriptCore. To rebuild it (needs Node.js):

```sh
cd Tools/markdown
npm install
npm run build
```

The source is [`Tools/markdown/src/index.js`](Tools/markdown/src/index.js). It enables raw HTML, typographer
quotes, `==mark==`, `^sup^`, `~sub~`, footnotes, heading ids, and `tab:` links that open in a new tab.

## Debug snapshots

Debug builds can render their own windows to PNG, which works without Screen Recording permission:

```sh
BEARBLOG_SNAPSHOT=/tmp/shot.png "build/Bear Blog.app/Contents/MacOS/BearBlog"
BEARBLOG_SNAPSHOT_SETTINGS=1 BEARBLOG_SNAPSHOT=/tmp/shot.png "build/Bear Blog.app/Contents/MacOS/BearBlog"   # also the Settings window, as shot-1.png
```

Glass and blur effects don't show up in these images (the sidebar renders blank), but layout does. They
are not suitable for marketing screenshots.

Other debug-only variables: `BEARBLOG_SNAPSHOT_DELAY` (seconds to wait, default 4), `BEARBLOG_SNAPSHOT_SCROLL`
(scroll offset) and `BEARBLOG_DATA_DIR` (use a different folder for the reader's saved state, so a run doesn't touch
your real feeds). Launch with `-bear.subdomain ""` to start signed out.
