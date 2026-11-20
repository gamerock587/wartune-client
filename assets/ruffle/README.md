# Bundled Flash emulator

Ruffle 0.7.1 (stable, built 2026-10-07), from the official npm package
`@ruffle-rs/ruffle@0.7.1` at https://www.npmjs.com/package/@ruffle-rs/ruffle.

Keep `ruffle.js`, both `core.ruffle.*.js` chunks and both `.wasm` files together.
The MIT and Apache license files are included. Source maps are omitted.

`RuffleInjector` executes the loader at document start in every frame and serves
the runtime files from `/__wartune_ruffle__/` on the current page's origin using
WebView request interception. No CDN is needed for the emulator. The game itself
still needs its servers and internet access.

When upgrading, replace all runtime files together and run `flutter test` plus
an on-device game loading check. Ruffle initialization alone does not prove that
the complete game is compatible.
