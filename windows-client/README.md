# Wartune Desktop

A separate Windows client for `https://7.wan.com/game/play?sid=783`.

Run `dist/WartuneDesktop.exe`. Log in on the game page. The client saves your
website session, local storage and cache under:

`%LOCALAPPDATA%\Invnty\WartuneDesktop`

Cookies are flushed every 15 seconds and when a window closes. Session cookies
are restored after the legacy engine initializes, preserving HttpOnly, Secure,
domain, path and expiry attributes. Passwords are not collected or stored by the
launcher. A server-expired or revoked login still requires signing in again.

The client uses the **installed** 32-bit MiniBlink `node.dll`
from `C:\Program Files (x86)\7Road\wan\wartune`. Keep that installation.
Flash 32.0.0.371 is loaded separately from
`%LOCALAPPDATA%\Invnty\WartuneRuntime\plugins`. The official installation's
Flash 11.5 plugin crashes in JIT-generated ActionScript code during Wartune loading;
two Windows crash dumps confirmed this. The newer plugin replaces that runtime.
The original launcher is not started or modified. No Adobe/7Road binaries are
bundled in this project. This remains a legacy browser runtime intended for the
game, not general browsing.

## Controls

- Play Wartune: open the configured server.
- Back / Reload (F5): navigation and retry.
- Zoom − / Zoom +: resize the game page.
- Fullscreen (F11): hide the toolbar and window borders; F11 returns.
- Profile folder: open the folder containing your saved session and cache.
- Login popup windows share the same session.

Close every client window before changing `launcher.ini` in the profile folder.
`RuntimePath` selects the installed runtime directory; `GameUrl` selects an HTTPS
game address. Do not share the profile folder: cookies may grant account access.

## Build and verify

Requires CMake and Visual Studio 2022 with Desktop development with C++.
First-time runtime setup also requires Python and `pefile`.
The program uses a static C++ runtime and requires no Flutter or .NET installation.

```powershell
python -m pip install pefile
./windows-client/setup-flash.ps1
./windows-client/build.ps1
python windows-client/tests/smoke.py
```

Setup extracts the NPAPI DLL from an archived original Adobe installer; it does
not run the installer or install a system-wide browser plugin. SHA-256 hashes
and Adobe Authenticode signatures are verified before copying the DLL.

The integration test runs two hidden processes against a local HTTP test server.
It uses `%LOCALAPPDATA%\Invnty\WartuneDesktop-Test`, not the normal game profile.
It checks actual Flash bytecode execution, session/persistent cookie restoration,
HttpOnly protection, and localStorage persistence across process restarts.
No game credentials are needed. Full gameplay needs validation with a live login.

Engine ABI reference: https://github.com/weolar/miniblink49/tree/master/wke
