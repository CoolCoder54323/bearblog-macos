import AppKit
import SwiftUI

/// "Version 1.2.0 is available" at the bottom of the sidebar.
struct UpdateNotice: View {
    @Environment(UpdateChecker.self) private var updates

    var body: some View {
        if let version = updates.notice {
            HStack(spacing: 6) {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(.blue)
                Button("Version \(version) is available") { NSWorkspace.shared.open(UpdateChecker.releasesPage) }
                    .buttonStyle(.link)
                    .lineLimit(1)
                    .help("Open the download page on GitHub")
                Spacer(minLength: 0)
                Button {
                    updates.skip()
                } label: {
                    Image(systemName: "xmark").accessibilityLabel("Skip this version")
                }
                .buttonStyle(.borderless)
                .help("Skip this version")
            }
            .font(.callout)
            .padding(.horizontal, 12)
        }
    }
}

/// The app menu's "Check for Updates…", which always answers, unlike the automatic check.
struct CheckForUpdatesButton: View {
    let updates: UpdateChecker
    @State private var checking = false

    var body: some View {
        Button("Check for Updates…") {
            checking = true
            Task {
                let outcome = await updates.check()
                checking = false
                show(outcome)
            }
        }
        .disabled(checking)
    }

    private func show(_ outcome: UpdateChecker.Outcome) {
        let alert = NSAlert()
        switch outcome {
        case .available(let version):
            alert.messageText = "Version \(version) is available"
            alert.informativeText = "You have \(updates.currentVersion). Download it from GitHub and replace the app in Applications."
            alert.addButton(withTitle: "Open Download Page")
            alert.addButton(withTitle: "Later")
        case .upToDate:
            alert.messageText = "You're up to date"
            alert.informativeText = "Bear Blog \(updates.currentVersion) is the latest version."
        case .development(let latest):
            alert.messageText = "This is a development build"
            alert.informativeText = "You have \(updates.developmentBuild ?? updates.currentVersion). The latest release is \(latest)."
        case .failed(let message):
            alert.alertStyle = .warning
            alert.messageText = "Couldn't check for updates"
            alert.informativeText = message
        }
        let response = alert.runModal()
        if case .available = outcome, response == .alertFirstButtonReturn { NSWorkspace.shared.open(UpdateChecker.releasesPage) }
    }
}
