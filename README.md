# HA Tray

A native macOS menu bar app for Home Assistant. Control devices, check sensor values, and see your home's energy readings at a glance.

## Install

HA Tray requires macOS 14 or later and an Apple silicon Mac. Get the latest build from [GitHub Releases](https://github.com/nodeless-dev/HA_Tray/releases/latest), open the disk image, and drag HA Tray to Applications. See the release notes for signing and notarization details.

Check for updates in **Réglages → À propos**. Signed distribution builds use Sparkle to download, verify, and install GitHub releases from the app. Ad hoc signed builds link to the release archive for manual installation.

## Connect to Home Assistant

1. Create a long-lived access token in your Home Assistant user profile.
2. Open **Réglages → Connexion** and enter a local address, a remote HTTPS address, or both. Paste the token, test the connection, and save.
3. Add and organize entities from the **Raccourcis** screen.
4. In **Réglages → Général**, choose whether the menu groups shortcuts by room and entity type.

HA Tray stores the token in the macOS Keychain. In automatic mode it tries the local address first, then the remote address. For local HTTP, the app requires an explicitly configured Wi-Fi network. Use HTTPS for encrypted connections.

## Energy widget

In the shortcuts window, click **+ → Widgets → Énergie**, then choose the matching Home Assistant entities. The energy widget appears as one item in the sidebar and as one card in the menu bar:

| Reading | Entity value |
| --- | --- |
| Solar production | Instantaneous power, e.g. W or kW |
| Home consumption | Instantaneous power for the whole home, e.g. W or kW |
| Battery charge | State of charge in % |

Choose the entities from the sensor picker or enter their IDs. The widget uses the app's existing state connection.

## Development

Build with Swift 6.1 or later and a macOS SDK:

```sh
./scripts/build-app.sh
./scripts/test.sh
```

The build produces `dist/HA Tray.app`. For WebSocket and reconnection checks against a local test server, run `python3 Tests/Performance/run_integration.py`.

Local builds use ad hoc signing by default. See [Publish a release](#publish-a-release) for signed distribution builds.

### Publish a release

Use the tools from the [Sparkle 2.11 release](https://github.com/sparkle-project/Sparkle/releases/tag/2.11.0). The project's update key is stored in the maintainer's macOS Keychain under the `ha-tray` account. The corresponding public key is in `Support/SparklePublicKey.txt`. Set `SIGNING_IDENTITY` to your Developer ID Application identity when running `./scripts/build-app.sh` to enable Sparkle. Use the existing signing key when publishing updates.

Notarize and staple the signed app before archiving it. Use a fresh release directory containing the ZIP and any release notes you want to embed. The tag must match `CFBundleShortVersionString`.

```sh
mkdir -p dist/release
/usr/bin/ditto -c -k --sequesterRsrc --keepParent 'dist/HA Tray.app' dist/release/HA-Tray-0.7.0.zip
generate_appcast --account ha-tray --maximum-deltas 0 --embed-release-notes \
  --download-url-prefix https://github.com/nodeless-dev/HA_Tray/releases/download/v0.7.0/ dist/release
```

Attach the archive and the generated, signed `appcast.xml` to the same GitHub release. The app reads the feed from the latest stable release, so include both assets before marking a release as latest.

Third-party material is documented in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
