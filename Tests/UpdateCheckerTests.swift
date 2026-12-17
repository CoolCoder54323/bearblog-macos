import Foundation
import Testing

@MainActor
@Suite("UpdateChecker")
struct UpdateCheckerTests {
    private let defaults: UserDefaults
    private let suite = "BearBlogTests-\(UUID().uuidString)"

    init() throws { defaults = try #require(UserDefaults(suiteName: suite)) }

    private func checker(_ server: StubServer, version: String = "0.1.0", build: String? = nil) -> UpdateChecker {
        UpdateChecker(currentVersion: version, developmentBuild: build, session: server.session, defaults: defaults)
    }

    private func release(_ tag: String) -> StubServer { StubServer(#"{"tag_name": "\#(tag)", "draft": false}"#) }

    @Test(arguments: [
        ("0.1.1", "0.1.0", true), ("0.10.0", "0.9.9", true), ("1.0", "0.9.9", true), ("0.1.0", "0.1.0", false),
        ("1.0.0", "1.0", false), ("0.1.0", "0.2.0", false), ("beta", "0.1.0", false), ("1.0", "dev", false)
    ])
    func comparesVersions(version: String, current: String, newer: Bool) {
        #expect(UpdateChecker.isNewer(version, than: current) == newer)
    }

    @Test func tellsAboutANewerVersionAndRemembersIt() async {
        defer { defaults.removePersistentDomain(forName: suite) }
        let checker = checker(release("v0.2.0"))
        #expect(checker.notice == nil)
        #expect(await checker.check() == .available("0.2.0"))
        #expect(checker.notice == "0.2.0")
        #expect(self.checker(StubServer(status: 500)).notice == "0.2.0", "Still shown after a relaunch")
        #expect(self.checker(StubServer(status: 500), version: "0.2.0").notice == nil, "Gone once updated")
    }

    @Test func staysQuietWhenUpToDate() async {
        defer { defaults.removePersistentDomain(forName: suite) }
        let checker = checker(release("v0.1.0"))
        #expect(await checker.check() == .upToDate)
        #expect(checker.notice == nil)
    }

    @Test func developmentBuildsOnlyNameTheLatestRelease() async {
        defer { defaults.removePersistentDomain(forName: suite) }
        let checker = checker(release("v0.2.0"), build: "0.1.0-9-gabc1234")
        #expect(await checker.check() == .development(latest: "0.2.0"))
        #expect(checker.notice == nil)
        #expect(self.checker(release("v0.2.0"), build: "").developmentBuild == nil, "Releases have an empty label")
    }

    @Test func skippingHidesOnlyThatVersion() async {
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = checker(release("v0.2.0"))
        _ = await first.check()
        first.skip()
        #expect(first.notice == nil)

        let second = checker(release("v0.3.0"))
        #expect(second.notice == nil)
        _ = await second.check()
        #expect(second.notice == "0.3.0")
    }

    @Test func checksOncePerDay() async {
        defer { defaults.removePersistentDomain(forName: suite) }
        let server = release("v0.2.0")
        let checker = checker(server)
        let now = Date()
        await checker.checkIfDue(now: now)
        await checker.checkIfDue(now: now.addingTimeInterval(3600))
        #expect(server.requests.count == 1)
        await checker.checkIfDue(now: now.addingTimeInterval(25 * 3600))
        #expect(server.requests.count == 2)
    }

    @Test func failuresAreRetriedAndKeepTheAppQuiet() async {
        defer { defaults.removePersistentDomain(forName: suite) }
        let server = StubServer(status: 403)
        let checker = checker(server)
        await checker.checkIfDue()
        await checker.checkIfDue()
        #expect(server.requests.count == 2)
        #expect(checker.notice == nil)
        guard case .failed = await self.checker(release("nightly")).check() else {
            Issue.record("A tag that isn't a version should fail")
            return
        }
    }
}
