# Contributing

Thanks for helping! Bug reports, ideas and pull requests are all welcome.

## Reporting a problem

[Open an issue](../../issues/new) with your macOS version, the app version (**Bear Blog → About Bear Blog**) and the
steps that cause it. Never paste your API key, and check screenshots for private drafts.

Security problems: see [SECURITY.md](SECURITY.md). Problems with Bear Blog itself (the website, your account, the API)
go to [Bear Blog](https://bearblog.dev), which doesn't make this app.

## Making a change

You need macOS 14 or later and the Xcode command line tools (`xcode-select --install`), not Xcode itself.

1. For anything bigger than a small fix, open an issue first so we can agree on it.
2. Fork the repo and create a branch.
3. `make run` builds and opens the app. [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) explains how the code is organized.
4. Add a test in `Tests/` when you change anything outside the views. Tests use a fake server and temporary folders,
   never the network or a real blog.
5. Run `make fix` to format the code and `make check` to run the checks. CI runs the same ones.
6. Open a pull request that says what changed and how you tested it. A screenshot helps for visible changes.

## What fits

- The app stays small, and has no Swift package dependencies. Please ask before adding one.
- It only talks to Bear Blog, the feeds people add, and GitHub (to look for updates). No analytics.
- Nothing is published, changed or deleted on someone's blog unless they ask for it.
