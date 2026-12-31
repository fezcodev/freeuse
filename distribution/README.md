# FreeUse distribution rehearsal

These scripts consume **already built** `.build/open-browser-use` and `.build/open-computer-use` (on macOS the app folder `.build/FreeUse.app` with that executable inside, and the window app `.build/app/FreeUse.app`). Run from a trusted Git checkout with Node 20.6+ and npm. Use a clean checkout of the same revision and root `package.json` version on every target. The scripts do not build, install, register the extension, start services, notarize, or publish.

## Stage locally

On Linux, after the native build:

```sh
work=$(mktemp -d)
node distribution/stage.mjs "$work/release"
```

The output directory must be new. `--build-dir DIR` selects a directory containing both executables instead of `.build`. The target is the running Node's OS and CPU; both executable headers must match. Use native Node and thin 64-bit builds, not universal Mach-O files. Header checks catch mix-ups, not malicious or broken builds.

The output contains two inspectable directories and their `.tgz` files from `npm pack --offline --ignore-scripts`:

- `freeuse-<os>-<cpu>`: both engines under `.build/`, on macOS also the window app, notices and a manifest restricted by npm `os` and `cpu`.
- `freeuse`: one portable CLI with exact-version optional dependencies for `darwin` and `linux` on `arm64` and `x64`. It ships the tracked working-tree files in `bin/`, `cli/`, `packages/bridge/src/` and `engines/browser/apps/chrome-extension/` (excluding fixtures and test modules), the bridge manifest, resolver, example, README and notices. Add new runtime files to Git before staging. Neither generated root manifest inherits development scripts.

The CLI imports `binary(name)` from `distribution/engines.mjs`. Source and local development packs use only their own `.build/`. With `freeuseNative: true` in the staged manifest, the resolver looks up the platform package relative to the front end, checks its name and version, and returns the executable path. Missing optional packages are an error when an engine is requested; there is no download, PATH lookup or local-build fallback.

A single run only produces the **current** native target. Before a future public release, reserve and verify ownership of all package names, collect and test all four matching native tarballs, compare the portable contents and retain just one front end. Do not distribute partial output after a failed run. Staging is not release approval.

## macOS: explicit Developer ID signing

Only `sign` requests a signing identity. On a release Mac with an existing Developer ID Application identity, supply its full display name and the expected ten-character Team ID. Example template (replace both placeholders):

```sh
work=$(mktemp -d)
team=ABCDEFGHIJ
identity="Developer ID Application: Example Company ($team)"
node distribution/sign-macos.mjs sign "$work/signed" "$team" "$identity"
node distribution/sign-macos.mjs verify "$work/signed" "$team"
node distribution/stage.mjs "$work/release" --build-dir "$work/signed" --team-id "$team"
```

Signing works on fresh copies, not the original builds. It invokes `/usr/bin/codesign` with hardened runtime, an identifier for each program and a secure timestamp; the desktop engine and the window app are signed as whole app folders. **Signing uses the Mac's signing key and contacts Apple's timestamp service.** No identity discovery or key import is performed. `verify` only checks signatures. Signing and macOS staging both run strict verification against the expected identifier, Apple Developer ID Application certificate chain and team. This is not notarization, Gatekeeper assessment or a test of macOS permissions.

## Offline tests

```sh
node --test distribution/distribution.test.mjs
```

Tests inspect signing arguments without invoking Apple tools. On Linux they also pack temporary synthetic binaries, extract the tarballs into a temporary `node_modules` layout, run CLI version discovery and exercise missing, matching and mismatched native dependencies. They never run the fake engines. Real macOS signing and native smoke tests are separate release checks.
