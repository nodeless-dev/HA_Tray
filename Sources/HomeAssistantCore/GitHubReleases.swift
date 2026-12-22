import Foundation

public struct GitHubRelease: Decodable, Equatable, Sendable {
    private struct Asset: Decodable, Equatable, Sendable {
        let name: String
        let browserDownloadURL: URL
        let state: String

        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadURL = "browser_download_url"
            case state
        }
    }

    public let tagName: String
    private let draft: Bool
    private let prerelease: Bool
    private let assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case draft, prerelease, assets
    }

    public var pageURL: URL {
        GitHubReleases.releasesURL.appending(path: "tag").appending(component: tagName)
    }

    public var installerURL: URL? {
        for extensionName in ["dmg", "zip"] {
            if let asset = assets.first(where: { asset in
                guard asset.state == "uploaded",
                      URL(filePath: asset.name).pathExtension.lowercased() == extensionName,
                      !asset.name.contains("/") else { return false }
                let expected = GitHubReleases.releasesURL.appending(path: "download")
                    .appending(component: tagName).appending(component: asset.name)
                return asset.browserDownloadURL == expected
            }) {
                return asset.browserDownloadURL
            }
        }
        return nil
    }

    public func isNewer(than installedVersion: String) throws -> Bool {
        guard !draft, !prerelease else { return false }
        guard let available = Self.versionComponents(tagName),
              let installed = Self.versionComponents(installedVersion) else { throw GitHubReleases.Failure.invalidVersion }
        return installed.lexicographicallyPrecedes(available)
    }

    private static func versionComponents(_ version: String) -> [Int]? {
        let value = version.hasPrefix("v") ? version.dropFirst() : version[...]
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        let numbers = parts.compactMap { part -> Int? in
            guard !part.isEmpty, part.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
            return Int(part)
        }
        return numbers.count == parts.count ? numbers : nil
    }
}

public enum GitHubReleases {
    public static let releasesURL = URL(string: "https://github.com/nodeless-dev/HA_Tray/releases")!
    private static let latestAPIURL = URL(string: "https://api.github.com/repos/nodeless-dev/HA_Tray/releases/latest")!

    public enum Failure: LocalizedError {
        case unavailable
        case rateLimited
        case invalidVersion

        public var errorDescription: String? {
            switch self {
            case .unavailable: "Impossible de consulter les versions GitHub. Réessayez plus tard."
            case .rateLimited: "La limite de requêtes GitHub est atteinte. Réessayez plus tard."
            case .invalidVersion: "La version publiée n’a pas un numéro compatible."
            }
        }
    }

    public static func latest() async throws -> GitHubRelease? {
        var request = URLRequest(url: latestAPIURL, timeoutInterval: 12)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse,
              response.url == latestAPIURL else { throw Failure.unavailable }
        switch response.statusCode {
        case 200: return try JSONDecoder().decode(GitHubRelease.self, from: data)
        case 404: return nil
        case 429: throw Failure.rateLimited
        case 403 where response.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0":
            throw Failure.rateLimited
        default: throw Failure.unavailable
        }
    }
}
