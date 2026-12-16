import AppKit
import SwiftUI

@main
struct BearBlogApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()
    @State private var feeds = FeedStore()
    @State private var updates = UpdateChecker()

    var body: some Scene {
        WindowGroup("Bear Blog") {
            RootView()
                .environment(model)
                .environment(feeds)
                .environment(updates)
                .frame(minWidth: 1120, minHeight: 600) // sidebar 200 + list 280 + editor/preview 2×200 + inspector 240
        }
        .windowToolbarStyle(.unified)
        .commands {
            SidebarCommands()
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appInfo) {
                Button("About Bear Blog") {
                    NSApplication.shared.orderFrontStandardAboutPanel(options: [
                        .applicationVersion: updates.developmentBuild ?? updates.currentVersion
                    ])
                    NSApplication.shared.activate()
                }
                CheckForUpdatesButton(updates: updates)
            }
        }

        Settings {
            SettingsView()
                .environment(model)
                .environment(feeds)
        }
    }
}

/// A bare `swiftc` build has no Xcode run loop glue, so make sure we come to the front as a normal app.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        #if DEBUG
        DebugSnapshot.scheduleIfRequested()
        #endif
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

/// Three columns: sidebar, list (content) and detail. Each column owns its toolbar items,
/// so they line up with the column they act on.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(FeedStore.self) private var feeds
    @Environment(UpdateChecker.self) private var updates
    @AppStorage(Prefs.checkForUpdates) private var checkForUpdates = true
    @AppStorage(Prefs.appearance) private var appearance: AppAppearance = .system
    @AppStorage(Prefs.refreshMinutes) private var refreshMinutes = 30
    #if DEBUG
    @Environment(\.openSettings) private var openSettings
    #endif

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320)
        } content: {
            content
                .modifier(OpaqueTopBar())
                .navigationSplitViewColumnWidth(min: 280, ideal: 340, max: 520)
        } detail: {
            detail
        }
        .modifier(HiddenToolbarBackground())
        .task(id: model.subdomain) {
            if let client = model.client {
                await feeds.ensureSubscribed(to: client.feedURL, title: "\(client.subdomain) (my blog)")
            }
            await feeds.refreshIfNeeded()
        }
        .task(id: refreshMinutes) {
            // Background refresh; 0 = off.
            guard refreshMinutes > 0 else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(refreshMinutes) * 60 * 1_000_000_000)
                if Task.isCancelled { break }
                await feeds.refreshAll()
            }
        }
        .task(id: checkForUpdates) {
            // Asks GitHub once a day at most; the loop covers an app that stays open for days.
            while checkForUpdates, !Task.isCancelled {
                await updates.checkIfDue()
                try? await Task.sleep(for: .seconds(6 * 3600))
            }
        }
        .onChange(of: appearance, initial: true) { appearance.apply() }
        #if DEBUG
        .task {
            if ProcessInfo.processInfo.environment["BEARBLOG_SNAPSHOT_SETTINGS"] != nil { openSettings() }
        }
        #endif
    }

    @ViewBuilder private var content: some View {
        switch model.section {
        case .none:
            ContentUnavailableView("Pick something in the sidebar", systemImage: "sidebar.left")
        case .reader(let feedID):
            FeedEntryColumn(feedID: feedID)
        case .some(let item):
            if let client = model.client {
                switch item {
                case .posts(let status): PostListColumn(client: client, status: status, isPage: false)
                case .pages: PostListColumn(client: client, status: nil, isPage: true)
                case .media: MediaGridColumn(client: client)
                case .settings: SettingsTabColumn(client: client)
                case .reader: EmptyView()
                }
            } else {
                ContentUnavailableView(
                    "Not signed in", systemImage: "person.crop.circle.badge.questionmark",
                    description: Text("Connect your Bear blog to manage posts, media and settings."))
            }
        }
    }

    @ViewBuilder private var detail: some View {
        switch model.section {
        case .none:
            Color.clear
        case .reader:
            ArticleColumn()
        case .some(let item):
            if let client = model.client {
                switch item {
                case .posts, .pages: PostDetailColumn(client: client)
                case .media: MediaDetailColumn()
                case .settings: SettingsEditorColumn(client: client)
                case .reader: EmptyView()
                }
            } else {
                SignInView()
            }
        }
    }
}

struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @Environment(FeedStore.self) private var feeds
    @State private var showingAddFeed = false
    @State private var showingSignIn = false
    @AppStorage(Prefs.showBadges) private var showBadges = true
    // @State (not @AppStorage) so withAnimation animates the rows in and out; persisted below.
    @State private var blogExpanded = UserDefaults.standard.object(forKey: "sidebar.blogExpanded") as? Bool ?? true
    @State private var feedsExpanded = UserDefaults.standard.object(forKey: "sidebar.feedsExpanded") as? Bool ?? true

    var body: some View {
        @Bindable var model = model
        List(selection: $model.section) {
            Section {
                if blogExpanded {
                    Label("All Posts", systemImage: "doc.text").tag(SidebarItem.posts(nil))
                    Label("Drafts", systemImage: "pencil.line").tag(SidebarItem.posts(.draft))
                    Label("Published", systemImage: "checkmark.circle").tag(SidebarItem.posts(.published))
                    Label("Scheduled", systemImage: "calendar.badge.clock").tag(SidebarItem.posts(.scheduled))
                    Label("Pages", systemImage: "doc.richtext").tag(SidebarItem.pages)
                    Label("Media", systemImage: "photo.on.rectangle").tag(SidebarItem.media)
                    Label("Blog Settings", systemImage: "gearshape").tag(SidebarItem.settings)
                }
            } header: {
                CollapsibleHeader(
                    title: model.client == nil ? "Blog" : "\(model.subdomain).bearblog.dev",
                    isExpanded: $blogExpanded)
            }

            Section {
                if feedsExpanded {
                    Label("All Feeds", systemImage: "dot.radiowaves.up.forward")
                        .badge(showBadges ? feeds.unreadCount() : 0)
                        .tag(SidebarItem.reader(nil))
                    ForEach(feeds.subscriptions) { subscription in
                        Label(subscription.title, systemImage: "newspaper")
                            .lineLimit(1)
                            .badge(showBadges ? feeds.unreadCount(for: subscription.id) : 0)
                            .tag(SidebarItem.reader(subscription.id))
                            .help(subscription.feedURL.absoluteString)
                            .contextMenu {
                                Button("Refresh") { Task { await feeds.reload(subscription) } }
                                if let site = subscription.siteURL {
                                    Button("Open Website") { LinkPolicy.open(site) }
                                }
                                Button("Copy Feed URL") { copy(subscription.feedURL.absoluteString) }
                                Divider()
                                Button("Mark All as Read") { feeds.markAllRead(feedID: subscription.id) }
                                Button("Unsubscribe", role: .destructive) {
                                    if model.section == .reader(subscription.id) { model.section = .reader(nil) }
                                    feeds.remove(subscription)
                                }
                            }
                    }
                }
            } header: {
                CollapsibleHeader(title: "Feeds", isExpanded: $feedsExpanded)
            }
        }
        .listStyle(.sidebar)
        .onChange(of: blogExpanded) { UserDefaults.standard.set(blogExpanded, forKey: "sidebar.blogExpanded") }
        .onChange(of: feedsExpanded) { UserDefaults.standard.set(feedsExpanded, forKey: "sidebar.feedsExpanded") }
        .toolbar {
            // Sits beside the sidebar toggle, like Notes' "New Folder" button.
            ToolbarItem {
                Button {
                    showingAddFeed = true
                } label: {
                    AddFeedIcon()
                }
                .help("Add a feed or blog to read")
            }
        }
        .onChange(of: model.section) { model.entrySelection = nil }
        .safeAreaInset(edge: .bottom) { footer }
        .sheet(isPresented: $showingAddFeed) { AddFeedSheet() }
        .sheet(isPresented: $showingSignIn) { SignInView(onDone: { showingSignIn = false }).frame(width: 460, height: 360) }
    }

    private var footer: some View {
        VStack(spacing: 2) {
            UpdateNotice()
            accountBar
        }
    }

    private var accountBar: some View {
        HStack {
            SettingsLink { Image(systemName: "gearshape") }
                .buttonStyle(.borderless)
                .help("Settings (⌘,)")
            Spacer()
            if model.client != nil {
                Menu {
                    Button("Open Blog") { if let c = model.client { NSWorkspace.shared.open(c.blogURL) } }
                    Button("Open Dashboard") {
                        if let c = model.client { NSWorkspace.shared.open(URL(string: "https://bearblog.dev/\(c.subdomain)/dashboard/")!) }
                    }
                    Divider()
                    Button("Sign Out", role: .destructive) { model.signOut() }
                } label: {
                    Label(model.subdomain, systemImage: "person.crop.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Account")
            } else {
                Button("Sign In…") { showingSignIn = true }
                    .buttonStyle(.borderless)
                    .help("Connect your Bear blog with an API key")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

/// Like Notes: the toolbar takes the colour of the list. A zero-height inset whose background reaches
/// up under the toolbar keeps rows from showing through the title and buttons when the list scrolls.
struct OpaqueTopBar: ViewModifier {
    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .top, spacing: 0) {
            Color.clear
                .frame(height: 0)
                .background(Color(nsColor: .textBackgroundColor).ignoresSafeArea(edges: .top))
        }
    }
}

/// No toolbar background or separator line, like Notes. The list column draws its own opaque band
/// (`OpaqueTopBar`), so scrolled rows still don't show through the title and buttons.
struct HiddenToolbarBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        } else {
            content
        }
    }
}

/// Feed waves with a "+" badge, in the style of Notes' new-folder icon.
/// SF Symbols has no badge.plus variant of the feed symbol, so it's composed.
struct AddFeedIcon: View {
    var body: some View {
        Image(systemName: "dot.radiowaves.up.forward")
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 9, weight: .bold))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Color(nsColor: .windowBackgroundColor), .primary)
                    .offset(x: 5, y: 4)
            }
            .padding(.trailing, 3)
            .accessibilityLabel("Add Feed")
    }
}

/// Sidebar section header whose chevron is always visible (the system one only appears on hover).
struct CollapsibleHeader: View {
    let title: String
    @Binding var isExpanded: Bool

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.25)) { isExpanded.toggle() }
        } label: {
            HStack {
                Text(title).lineLimit(1)
                Spacer()
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .rotationEffect(.degrees(isExpanded ? 0 : -90))
                    .padding(.trailing, 6)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isExpanded ? "Collapse \(title)" : "Expand \(title)")
        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
    }
}

func copy(_ string: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(string, forType: .string)
}

/// Small error banner shared by the columns.
struct ErrorBanner: View {
    let message: String
    var onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
            Text(message).lineLimit(4).textSelection(.enabled)
            Spacer()
            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help("Dismiss")
        }
        .font(.callout)
        .padding(8)
        .background(.red.opacity(0.1))
    }
}

#if DEBUG
/// `BEARBLOG_SNAPSHOT=/path/out.png` renders the window (toolbar included) to a PNG after launch,
/// then quits. Lets layout be checked without Screen Recording permission.
enum DebugSnapshot {
    static func scheduleIfRequested() {
        guard let path = ProcessInfo.processInfo.environment["BEARBLOG_SNAPSHOT"] else { return }
        let delay = Double(ProcessInfo.processInfo.environment["BEARBLOG_SNAPSHOT_DELAY"] ?? "") ?? 4
        if let amount = Double(ProcessInfo.processInfo.environment["BEARBLOG_SNAPSHOT_SCROLL"] ?? "") {
            // Scroll every scroll view down a bit, to check how content looks under the toolbar.
            DispatchQueue.main.asyncAfter(deadline: .now() + delay - 1) {
                @MainActor func visit(_ view: NSView) {
                    if let scroll = view as? NSScrollView, let doc = scroll.documentView, doc.frame.height > scroll.frame.height {
                        scroll.contentView.scroll(to: NSPoint(x: 0, y: amount))
                        scroll.reflectScrolledClipView(scroll.contentView)
                    }
                    view.subviews.forEach(visit)
                }
                NSApp.windows.forEach { $0.contentView.map(visit) }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            // Main window to `path`; any other window (e.g. Settings) to `path-1.png`, `path-2.png`…
            for (index, window) in NSApp.windows.filter(\.isVisible).enumerated() {
                guard let frameView = window.contentView?.superview,
                    let rep = frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds)
                else { continue }
                frameView.cacheDisplay(in: frameView.bounds, to: rep)
                let out = index == 0 ? path : path.replacingOccurrences(of: ".png", with: "-\(index).png")
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))
            }
            NSApp.terminate(nil)
        }
    }
}
#endif
