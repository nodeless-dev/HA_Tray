# HA Tray

A native macOS menu bar app for Home Assistant. Control devices, check sensor values, and see your home's energy readings at a glance.

## Install

HA Tray requires macOS 14 or later and an Apple silicon Mac. Get the latest build from [GitHub Releases](https://github.com/nodeless-dev/HA_Tray/releases/latest), open the disk image, and drag HA Tray to Applications. See the release notes for signing and notarization details.

HA Tray checks GitHub for a new stable release at launch. Open **Réglages → Mises à jour** to change this behavior, check manually, or download a new version. Quit HA Tray before replacing the installed app.

## Connect to Home Assistant

1. Create a long-lived access token in your Home Assistant user profile.
2. Open **Réglages → Connexion** and enter a local address, a remote HTTPS address, or both. Paste the token, test the connection, and save.
3. Open **Réglages → Raccourcis** to add the entities you want to see and control.
4. In **Réglages → Général**, choose whether the menu groups shortcuts by room and entity type.

HA Tray stores the token in the macOS Keychain. In automatic mode it tries the local address first, then the remote address. For local HTTP, the app requires an explicitly configured Wi-Fi network. Use HTTPS for encrypted connections.

## Energy widget

Open **Réglages → Énergie**, enable the widget, and choose the matching Home Assistant entities:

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

Local builds use ad hoc signing by default. Supply `SIGNING_IDENTITY` to build with a different signing identity. For distribution through Gatekeeper, sign with Developer ID and notarize the build. GitHub Releases uses stable tags matching `CFBundleShortVersionString`, such as `v0.7.0`, with a DMG or ZIP uploaded as a release asset.

Third-party material is documented in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
