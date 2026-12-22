import Foundation
import Testing
@testable import HomeAssistantCore

@Test func githubUpdatesCompareStableVersionsNumerically() throws {
    let release = try decodeRelease(tag: "v0.10.0")
    #expect(try release.isNewer(than: "0.9.9"))
    #expect(try !release.isNewer(than: "0.10.0"))
    #expect(try !release.isNewer(than: "1.0.0"))
    let prerelease = try decodeRelease(tag: "v5.0.0-beta.1", prerelease: true)
    #expect(try !prerelease.isNewer(than: "0.9.9"))
    let malformed = try decodeRelease(tag: "nightly")
    #expect(throws: GitHubReleases.Failure.self) { try malformed.isNewer(than: "0.9.9") }
}

@Test func githubUpdatesLinkOnlyToUploadedAssetsOnTheProjectRelease() throws {
    let prefix = "https://github.com/nodeless-dev/HA_Tray/releases/download/v0.10.0/"
    let release = try decodeRelease(tag: "v0.10.0", assets: [
        ["name": "untrusted.dmg", "browser_download_url": "https://example.com/untrusted.dmg", "state": "uploaded"],
        ["name": "HA-Tray.zip", "browser_download_url": prefix + "HA-Tray.zip", "state": "uploaded"],
        ["name": "HA-Tray.dmg", "browser_download_url": prefix + "HA-Tray.dmg", "state": "uploaded"],
    ])
    #expect(release.installerURL?.absoluteString == prefix + "HA-Tray.dmg")
    #expect(release.pageURL.absoluteString == "https://github.com/nodeless-dev/HA_Tray/releases/tag/v0.10.0")
    let incomplete = try decodeRelease(tag: "v0.10.0", assets: [
        ["name": "HA-Tray.dmg", "browser_download_url": prefix + "HA-Tray.dmg", "state": "open"],
    ])
    #expect(incomplete.installerURL == nil)
}

private func decodeRelease(
    tag: String,
    prerelease: Bool = false,
    assets: [[String: String]] = []
) throws -> GitHubRelease {
    let data = try JSONSerialization.data(withJSONObject: [
        "tag_name": tag, "draft": false, "prerelease": prerelease, "assets": assets,
    ])
    return try JSONDecoder().decode(GitHubRelease.self, from: data)
}
