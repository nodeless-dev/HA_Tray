# HA Tray

A native macOS menu bar app for Home Assistant. Control devices, check sensor values, and see your home's energy readings at a glance.

## Install

HA Tray requires macOS 14 or later and an Apple silicon Mac. Get the latest build from [GitHub Releases](https://github.com/nodeless-dev/HA_Tray/releases/latest), open the disk image, and drag HA Tray to Applications. See the release notes for signing and notarization details.

Check for updates in **Réglages → À propos**. Starting with version 0.7.2, packaged builds use Sparkle to download, verify, and install GitHub releases from the app.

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

Packaged builds include Sparkle. Ad hoc signing is used by default. Only ad hoc builds require the library validation exception; Developer ID builds retain library validation. The app sandbox, hardened runtime, signed feed and signed update archives remain enabled.

### Publish a release

The project's EdDSA update key is stored in the maintainer's macOS Keychain under the `ha-tray` account. The corresponding public key is in `Support/SparklePublicKey.txt`. For Developer ID distribution, set `SIGNING_IDENTITY` when building the app, then notarize and staple the signed app before archiving it. Use the existing update signing key for every release.

```sh
./scripts/build-app.sh
SKIP_BUILD=1 ./scripts/create-dmg.sh
./scripts/create-appcast.sh
```

The appcast script uses the Sparkle tools downloaded by Swift Package Manager and produces a versioned release directory containing the ZIP and signed `appcast.xml`. It verifies both signatures and the archive metadata. An optional release notes file can be supplied as the second argument after the output directory.

Attach the ZIP, DMG and `appcast.xml` to the same GitHub release. The tag must match `CFBundleShortVersionString`. The app reads the feed from the latest stable release, so include all three assets before marking a release as latest.

Third-party material is documented in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
