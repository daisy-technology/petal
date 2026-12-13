import Foundation

/// A version like `0.2.0` or `v0.3.0-beta.2`, ordered the way SemVer orders them:
/// numbers first, and a pre-release (`-beta.2`) comes before the same version without one.
public struct Version: Comparable, CustomStringConvertible, Sendable {
    public let numbers: [Int]
    public let prerelease: [String]

    public init?(_ text: String) {
        var rest = Substring(text.trimmingCharacters(in: .whitespaces))
        if rest.first == "v" { rest = rest.dropFirst() }
        rest = rest.split(separator: "+", maxSplits: 1).first ?? ""
        let parts = rest.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard let core = parts.first else { return nil }
        let numbers = core.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard (1...3).contains(numbers.count), numbers.allSatisfy({ ($0 ?? -1) >= 0 }) else { return nil }
        self.numbers = numbers.map { $0! } + Array(repeating: 0, count: 3 - numbers.count)
        prerelease = parts.count > 1 ? parts[1].split(separator: ".").map(String.init) : []
        if parts.count > 1, prerelease.isEmpty { return nil }
    }

    public var isPrerelease: Bool { !prerelease.isEmpty }

    public var description: String {
        numbers.map(String.init).joined(separator: ".") + (prerelease.isEmpty ? "" : "-" + prerelease.joined(separator: "."))
    }

    public static func < (a: Version, b: Version) -> Bool {
        if a.numbers != b.numbers { return a.numbers.lexicographicallyPrecedes(b.numbers) }
        switch (a.prerelease.isEmpty, b.prerelease.isEmpty) {
        case (true, _): return false
        case (false, true): return true
        default: break
        }
        for (x, y) in zip(a.prerelease, b.prerelease) where x != y {
            switch (Int(x), Int(y)) {
            case let (i?, j?): return i < j
            case (.some, nil): return true
            case (nil, .some): return false
            default: return x < y
            }
        }
        return a.prerelease.count < b.prerelease.count
    }

    public static func == (a: Version, b: Version) -> Bool {
        a.numbers == b.numbers && a.prerelease == b.prerelease
    }
}

public enum Updates {
    public static let releasesURL = URL(string: "https://api.github.com/repos/daisy-technology/petal/releases?per_page=20")!

    public struct Release: Equatable, Sendable {
        public let version: Version
        /// The release's page on GitHub.
        public let page: URL
        /// `Petal.zip`, when the release has one.
        public let download: URL?
        /// `Petal.zip.sha256`, which the release workflow publishes next to it.
        public let checksum: URL?
    }

    /// The newest release in GitHub's list that is newer than `current`, or nil.
    /// Drafts are skipped; betas count only when `current` is itself a beta.
    /// Links are kept only when they point at github.com over https.
    public static func newer(than current: Version, in data: Data) -> Release? {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        let releases = list.compactMap { entry -> Release? in
            guard entry["draft"] as? Bool != true,
                  let tag = entry["tag_name"] as? String, let version = Version(tag),
                  current.isPrerelease || !version.isPrerelease,
                  let page = github(entry["html_url"])
            else { return nil }
            let assets = entry["assets"] as? [[String: Any]] ?? []
            func asset(_ name: String) -> URL? {
                assets.first { $0["name"] as? String == name }.flatMap { github($0["browser_download_url"]) }
            }
            return Release(version: version, page: page, download: asset("Petal.zip"), checksum: asset("Petal.zip.sha256"))
        }
        return releases.filter { $0.version > current }.max { $0.version < $1.version }
    }

    /// The SHA-256 that a `shasum -a 256` listing gives for `file`, lowercased, or nil.
    /// Lines look like `<64 hex>  dist/Petal.zip`; only the path's last part is compared.
    public static func sha256(of file: String, in listing: String) -> String? {
        for line in listing.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: " ", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let hash = parts[0].lowercased()
            var path = parts[1].trimmingCharacters(in: .whitespaces)
            if path.hasPrefix("*") { path.removeFirst() }  // binary-mode marker
            guard path.split(separator: "/").last.map(String.init) == file,
                  hash.count == 64, hash.allSatisfy(\.isHexDigit) else { continue }
            return hash
        }
        return nil
    }

    private static func github(_ value: Any?) -> URL? {
        guard let text = value as? String, let url = URL(string: text),
              url.scheme == "https", url.host == "github.com" else { return nil }
        return url
    }
}
