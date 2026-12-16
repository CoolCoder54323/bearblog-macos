# Security

## Reporting a vulnerability

Please report it privately with [this form](../../security/advisories/new), not in a public issue. Include the app
version and the steps to reproduce it, but not your API key.

Only the latest release gets fixes.

## How the app handles your data

- **API key:** stored in your macOS Keychain and sent only to `bearblog.dev`. Signing out deletes it.
- **Unsaved edits:** stored as plain files in `~/Library/Application Support/Bear Blog/Drafts`, and removed once saved
  or after 30 days.
- **Feeds:** subscriptions and cached articles are in `~/Library/Application Support/BearBlogMac`. Articles open with
  JavaScript off.
- **Network:** Bear Blog, the feeds you add, anything those articles load (such as images), and GitHub once a day to
  look for a new version, which you can turn off. There is no analytics.

## Checking a download

The app isn't signed with an Apple Developer ID, so macOS can't confirm who made it. Download it only from this
repository's [releases](../../releases). From v0.1.2 on, each release has a `SHA256SUMS` file. To check your download, run
this in the folder that holds both files:

```sh
shasum -a 256 --check --ignore-missing SHA256SUMS
```
