# Wartune Android client

The app now starts in **PC mode**: it discovers the Windows LAN server, pairs
once and streams the game with touch controls. See [server setup](lan-server/README.md).
The standalone Android/Ruffle implementation below remains in source for reference.

A separate native Windows client is available in [windows-client](windows-client/README.md).
It uses the locally installed 7Road Flash runtime and persists login sessions.

Flutter Android WebView client for https://7.wan.com/game/play?sid=783.

The APK bundles Ruffle 0.7.1 and initializes it synchronously at document start
in all frames, before the site's Flash detection runs. Runtime JS and WASM are
served locally through reserved same-origin URLs.

The client also handles two legacy game-page JavaScript problems (an obsolete
r2games.com domain assignment and a CustomEvent name collision), downloads public
assets from cdn-sqhw.7road.net through native networking, and provides a loopback
WebSocket-to-TCP bridge for s48-kabam-sq.7road.net:5000. The bridge uses a random
path token and accepts only the game origin. These host/port settings are specific
to the current server; other servers need their own verified configuration.

## Validation

```powershell
flutter analyze
flutter test
node --test test/ruffle_inject_test.cjs
flutter build apk --debug
```

APK: build/app/outputs/flutter-apk/app-debug.apk.

## Current compatibility status

On-device testing confirmed Flash detection, Ruffle/WASM initialization, the
Wartune illustrated loading screen, CDN binary downloads, and a connection from
the game frame through the native bridge to the game server. Full gameplay has
not been verified: the game still stalls during its Flash initialization after
loading its compressed UI configuration. A working emulator bootstrap does not
prove full Wartune compatibility. Temporary game-binary tracing is excluded from
the distributed build; game SWFs are downloaded unchanged from the game servers.

Use the terminal icon to inspect page, network, and emulator messages. A runtime
initialization message indicates emulator readiness, not successful game login.

Game assets with version hashes in their filenames are now cached in the app's private Android cache directory (256 MB limit). Unversioned config and account requests stay live. Android may reclaim this cache when storage is low; no shared-storage permission is required. Cache failures fall back to normal downloads.
