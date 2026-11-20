# Wartune local streaming server

Run `WartuneServer.exe`. It runs in the background with no console, taskbar
button, or visible game window. Keep `WartuneDesktop.exe` beside it: this is its
private rendering worker. The normal desktop client remains separate.

On Android, open Wartune Launcher. It searches by UDP broadcast and, when no
reply arrives, scans `192.168.100.1` through `192.168.100.254` on the Wartune
server port. This works with routed/mesh Wi-Fi where broadcasts cannot cross
between the phone's subnet and the PC's subnet. After pairing it remembers the
PC's subnet, address, certificate and connection token. Manual IP entry is also
available. Both devices must be able to reach each other on the LAN.

Select the PC and enter the 8-digit code from:

`%LOCALAPPDATA%\Invnty\WartuneServer\pairing-code.txt`

Pairing is needed once. The game runs on Windows; Android only decodes the picture
and sends touches, drags, scrolling and text. The connection uses HTTPS/WSS with
a locally generated certificate; Android pins that certificate after discovery
and pairing. First pairing trusts the identity discovered on your local network.
Only one phone controls the game at a time. Pairing attempts are rate limited.

## Background behavior

- The engine uses an invisible, click-through, non-activating tool window. It
  does not capture your desktop or send input to other Windows applications.
- Flash uses a software-composited `wmode` so its game pixels can be streamed.
  Game SWF binaries are not modified. The legacy engine's disk cache is disabled
  in remote mode because cache hits skip the required script response hook.
- Sessions are saved in `%LOCALAPPDATA%\Invnty\WartuneDesktop-Remote`. On first
  launch, it imports cookies from your normal Wartune Desktop profile locally.
- The PC must remain powered on and awake. Lock-screen, sleep/resume and RDP
  transitions have not been validated. This runs in your signed-in Windows user
  session, not as a system service.
- Picture quality is 1280×720 JPEG at approximately 10 fps with latest-frame
  backpressure. This first version streams video and controls, **not audio**.
  The background engine's Windows audio session is muted; other apps are untouched.
- Disconnecting the phone pauses encoding while leaving the game session running.
- Browser JavaScript alerts appear inside the remote picture; confirmation
  dialogs default to cancel so a hidden Windows prompt cannot block the engine.

To stop it without showing a window:

```powershell
Start-Process ./WartuneServer.exe -ArgumentList '--stop' -WindowStyle Hidden
```

It does not add itself to Windows startup or change firewall settings. The server
uses UDP 47990 for discovery and TCP 47991 for encrypted streaming. If a firewall
blocks connections, allow those ports for this program from your local network.
No router port forwarding is needed or recommended for this LAN-only server.

## Build

Requires .NET 9 SDK, Visual Studio C++ tools and CMake on the build PC:

```powershell
./windows-client/setup-flash.ps1
./lan-server/build.ps1
flutter build apk --debug
```

Published server files are in `build/lan-server`; the APK is in
`build/app/outputs/flutter-apk/app-debug.apk`. The published .NET server includes
its runtime. The installed 7Road `node.dll` and separately verified Flash 32
NPAPI plugin are still needed, as described in `windows-client/README.md`.
