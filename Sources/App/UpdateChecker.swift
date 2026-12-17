import Foundation
import Observation

/// Looks for a newer release on GitHub, at most once a day, and remembers what it found.
/// It only tells people; downloading and installing stays manual because the app isn't signed with a Developer ID.
@MainActor
@Observable
final class UpdateChecker {
    nonisolated static let releasesPage = URL(string: "https://github.com/jpechaves/bearblog-macos/releases/latest")!
    private nonisolated static let endpoint = URL(string: "https://api.github.com/repos/jpechaves/bearblog-macos/releases/latest")!
    private nonisolated static let interval: TimeInterval = 24 * 3600

    private enum Key {
        static let latest = "updates.latestVersion"
        static let skipped = "updates.skippedVersion"
        static let lastCheck = "updates.lastCheck"
    }

    enum Outcome: Equatable { case available(String), upToDate, development(latest: String), failed(String) }

    let currentVersion: String
    /// The label `build.sh` gives builds that aren't releases, such as "0.1.3-9-gabc1234". Nil for a release.
    let developmentBuild: String?
    private var latestVersion: String?
    private var skippedVersion: String?
    private let session: URLSession
    private let defaults: UserDefaults

    init(
        currentVersion: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0",
        developmentBuild: String? = Bundle.main.infoDictionary?["BearBlogDevelopmentBuild"] as? String,
        session: URLSession = .shared,
        defaults: UserDefaults = .standard
    ) {
        self.currentVersion = currentVersion
        self.developmentBuild = developmentBuild.flatMap { $0.isEmpty ? nil : $0 }
        self.session = session
        self.defaults = defaults
        latestVersion = defaults.string(forKey: Key.latest)
        skippedVersion = defaults.string(forKey: Key.skipped)
    }

    /// The version to tell people about, unless they dismissed it or run a development build.
    var notice: String? {
        guard developmentBuild == nil else { return nil }
        guard let latestVersion, latestVersion != skippedVersion, Self.isNewer(latestVersion, than: currentVersion) else { return nil }
        return latestVersion
    }

    /// Hides the notice until there is an even newer version.
    func skip() {
        skippedVersion = latestVersion
        defaults.set(skippedVersion, forKey: Key.skipped)
    }

    /// The automatic check. Failures stay quiet and are retried the next time.
    func checkIfDue(now: Date = Date()) async {
        let last = defaults.object(forKey: Key.lastCheck) as? Date ?? .distantPast
        guard abs(now.timeIntervalSince(last)) >= Self.interval else { return }
        if case .failed = await check() { return }
        defaults.set(now, forKey: Key.lastCheck)
    }

    func check() async -> Outcome {
        struct Release: Decodable { let tagName: String }
        var request = URLRequest(url: Self.endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("BearBlogMac", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                return .failed("GitHub didn't answer as expected. Try again later.")
            }
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            let tag = try decoder.decode(Release.self, from: data).tagName
            guard let version = Self.version(fromTag: tag) else { return .failed("The latest release has an unexpected version (\(tag)).") }
            latestVersion = version
            defaults.set(version, forKey: Key.latest)
            if developmentBuild != nil { return .development(latest: version) }
            return Self.isNewer(version, than: currentVersion) ? .available(version) : .upToDate
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// "v1.2.0" → "1.2.0"; nil for anything that isn't numbers and dots.
    nonisolated static func version(fromTag tag: String) -> String? {
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        return numbers(version) == nil ? nil : version
    }

    nonisolated static func isNewer(_ version: String, than other: String) -> Bool {
        guard var left = numbers(version), var right = numbers(other) else { return false }
        let count = max(left.count, right.count)
        left += Array(repeating: 0, count: count - left.count)
        right += Array(repeating: 0, count: count - right.count)
        return right.lexicographicallyPrecedes(left)
    }

    private nonisolated static func numbers(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        return parts.contains(nil) ? nil : parts.compactMap { $0 }
    }
}
