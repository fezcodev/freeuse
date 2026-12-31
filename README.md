# FreeUse

Browser and desktop control for AI agents. One MCP server exposes the native tools over stdio, SSH, or authenticated HTTP. Run it on the machine with the browser or desktop; the agent can be elsewhere.

**Development preview.** Start with an unpacked Brave extension on Linux or macOS. There is no Chrome Web Store item, public npm release, or signed Mac installer. FreeUse uses a separate native host and socket directory from Open Browser Use. It does not install a service, sign you in, or modify a running bridge.

## Try the browser from source

Use Node.js 20.6+, npm, Make and Go 1.25.10 or newer. No `npm install` is needed. Run from a checkout you plan to keep: the browser points to files in that checkout.

```sh
make browser
node bin/freeuse.mjs setup --config ~/.config/freeuse/config.json
```

1. Use a **dedicated Brave test profile**. At `brave://extensions`, enable **Developer mode**, choose **Load unpacked**, and select the directory printed by setup. `node bin/freeuse.mjs extension` prints it again.
2. Copy the 32-letter ID from the **FreeUse** card. Register just that extension with Brave on this machine, substituting the actual ID:

   ```sh
   node bin/freeuse.mjs setup --config ~/.config/freeuse/config.json --extension-id YOUR_EXTENSION_ID
   ```

3. Reload the extension on `brave://extensions`. Check the popup and run:

   ```sh
   node bin/freeuse.mjs doctor --config ~/.config/freeuse/config.json --live
   ```

`setup` creates a browser-only config by default. Only `--extension-id` writes a native messaging manifest. Both operations accept identical files but refuse to replace different files. The manifest is named `dev.fezco.freeuse.json`. On macOS, Brave reads `~/Library/Application Support/Google/Chrome/NativeMessagingHosts`; on Linux, use `~/.config/BraveSoftware/Brave-Browser/NativeMessagingHosts`. It contains the absolute browser binary path and the one allowed extension origin. Moving the checkout or changing the unpacked extension ID requires reviewing the previous manifest. To disconnect, remove the extension in Brave and remove only that FreeUse manifest.

If the native host stops, the extension starts it again after 0.1 s, then 0.4 s and 1.6 s, and from then on about every 6 s. The popup shows the state and the last error.

`doctor` without `--live` checks the configuration and enabled binary paths only. `--live` also probes the extension and, when app control is enabled, reads macOS permissions without opening onboarding. Exit 3 means a live check was not ready. Don't run the underlying upstream installer commands.

## Connect an agent

For local use, give your MCP client **absolute paths**. A shell does not expand `~` in a JSON argument list.

```json
{
  "mcpServers": {
    "freeuse": {
      "command": "node",
      "args": ["/path/to/freeuse/bin/freeuse.mjs", "mcp", "--config", "/path/to/config.json"]
    }
  }
}
```

For remote stdio, run the following on the client, or use its arguments in the MCP config instead of `mcp`. The target needs an existing trusted SSH host entry, noninteractive authentication, Node on its noninteractive PATH, and a built checkout with its own local setup. Both paths after the hostname refer to the **target**:

```sh
node bin/freeuse.mjs connect devbox --remote-bin /path/to/freeuse/bin/freeuse.mjs --config /path/to/config.json
```

`connect` streams MCP over SSH; it doesn't edit client settings, copy credentials or start a listener. If the link dies silently, `connect` exits after 60 to 75 seconds; shorter outages keep the session. After an exit, reconnect the server in your MCP client if it doesn't do so itself. That starts a new session, which can't claim tabs that the lost one still has attached. The limit (`ServerAliveInterval=15`, `ServerAliveCountMax=4`) wins over your SSH config. With `ControlMaster`, the settings of the connection that is already open apply instead.

For HTTP, `serve --config FILE` requires a separate trusted configuration containing `host`, `port` and a private `tokenFile` with an existing bearer token. Use loopback or a private encrypted network; the server does not provide TLS. Don't reuse another service's port or tunnel configuration. It keeps up to 32 agent sessions; `maxSessions` changes that. When all are taken, a new agent replaces one that never called a tool, or else the one idle longest. A replaced agent reconnects as a new session, without its tabs.

## Using the tools

FreeUse packages the [upstream engines](UPSTREAM.md) and passes their tools through the bridge. The browser extension, native host and socket directory have separate FreeUse identities so the package can coexist with Open Browser Use.

- **Browser:** Start with `name_session` and `user_tabs`. Use `open_tab` or `claim_tab`, inspect the page with `page_info`, and use `cdp` or `run_action_plan` for interaction. Finish with `finalize_tabs`. The browser accepts at most 1 MiB per request, counted as JSON. A larger one fails with an error, so send the data in parts.
  - **Idle tabs:** FreeUse keeps a background tab visible to its page while an agent uses it: from the first mouse or key command on, or with `autoFocusEmulation: true` from `open_tab` and `claim_tab` on. After about 5 minutes without a call on that tab, also when the agent is gone, the page counts as hidden again. Its timers slow down, and animations and muted videos stop. Downloads, sound and form entries stay. The next call makes the page visible again first; some sites then load their data again. To keep a page working while no calls come, the agent sends `Emulation.setFocusEmulationEnabled` with `enabled: true` through `cdp` itself. That tab then stays awake until `close_tab` or `finalize_tabs`, even if the agent dies.
- **Mac apps:** Build with `npm run build` (macOS 14+, Swift 6.2). The engine is `.build/FreeUse.app`; start it only from inside that folder, because macOS lets just one process of a bare executable take screenshots. It never hands calls to an installed Open Computer Use. For an app-only config use `node bin/freeuse.mjs setup --config ~/.config/freeuse/apps.json --desktop-only --allow com.apple.calculator`. For a combined config omit `--desktop-only` and repeat the same allowlist on both setup runs. Then install [the FreeUse app](#the-freeuse-app-for-macos), which leads through the two permissions that macOS asks for. FreeUse can't use apps while the Mac is locked, or while Locked Use of Open Computer Use is installed. Several agents can take screenshots at the same time, also of the same app. If macOS delivers no picture within 5 s, the result says so and still has the tree. Upstream desktop actions can change focus or move the pointer. For a series of keys, pass `read_back: false` to `press_key`: each call then returns only `ok`, without tree or screenshot. Check the result with `get_app_state` after the last key.
- **Several tabs at once:** Calls to `navigate`, `wait_load`, `page_info` and `cdp` that name different tabs with `tab_id` run side by side, up to 6 per session. Navigations to one site are limited to 3 at once, and to one URL to 1. Calls on one tab keep their order. The timeouts of parallel `wait_load` calls run one after another, so a page that never loads can take about a minute to fail. Every other call runs alone, including `cdp` methods that reach beyond the tab, such as `Target.*` or cookies.

## The FreeUse app for macOS

One window and an icon in the menu bar: pause and resume agents, choose the apps they may use, turn the browser, Mac apps, the agent cursor and Agent Display on or off, and see permissions, server and log.

```sh
npm run build
node bin/freeuse.mjs app --config ~/.config/freeuse/config.json
```

The second command puts `FreeUse.app` into `/Applications`, or into `~/Applications` if you can't write there, and links it to that configuration. Run it again after an update, or after moving the checkout. It replaces only FreeUse's own app, and brings a running one back in the menu bar.

- **Permissions:** Press **Allow** in the app. It opens System Settings and shows what to do there. The permissions belong to the engine, `.build/FreeUse.app`, and not to the app, the terminal or Node.js. So a new version of the app or the server keeps them. With the default ad hoc signature, a new build of the engine loses both. `make` therefore builds it again only if its source has changed. To keep the permissions also then, build with `CODESIGN_IDENTITY="certificate name" npm run build`; a self-made code signing certificate is enough. Remove `.build/FreeUse.app` first when you change the certificate.
- **Who can change access:** only somebody at the Mac. Whatever gives agents more needs Touch ID or the password: resuming, allowing an app, and turning on the browser, Mac apps or Agent Display. Pausing and taking away take effect at once. Agents can't use the FreeUse app, and no MCP or HTTP call changes these settings.
- **Menu bar icon:** With it, the app opens at login. Turn it off in Settings, or drag it out of the menu bar with ⌘ held down. Open FreeUse again to get its window back.
- **Quitting** the app does not stop agents. Pause does.

The app changes the configuration file, and a running server follows it with the next call. It starts `bin/freeuse.mjs` for this, over a pipe that only the app has. If a LaunchAgent runs `serve` with the same configuration, the app also finds its log and can start it. FreeUse still installs no service itself.

## Trust boundaries

Only connect trusted clients. The browser tools include history, navigation and raw CDP. The desktop allowlist does not limit what sites the browser can visit. Use just one connected FreeUse test profile per OS account: `~/.freeuse/run` is separate from OBU, but multiple FreeUse profiles share it. Browser labels are not profile isolation. Treat all observed content as untrusted.

Every server requires an explicit config. Keep configs outside the repository. `tabsPaused`, `appsPaused` and allowlist changes take effect on subsequent tool calls. Restart for engine or transport changes. FreeUse rejects legacy `ocuCommand` and `obuCommand` overrides. Desktop control through the bridge requires macOS bundle IDs; the Linux engine builds and supports standalone MCP discovery, but isn't exposed behind macOS-only authorization. Windows sources are not integrated.

## Build, test and package

```sh
npm run build        # browser and desktop executables, on macOS also the app
npm test             # CLI, packaging, bridge and extension tests
npm run test:native  # Go tests and Linux Python 3 tests
npm run test:smoke   # after build: MCP discovery, pause and mock native messaging
swift test --package-path apps/mac   # the app, needs Xcode
npm pack             # rebuild a single development tarball for this OS and CPU
```

On GitHub, `main` gets the full checks on Linux and macOS. A pull request always gets the Linux ones. Its Mac job is skipped only if all its files are documentation, the browser extension, or the Linux or Windows desktop engine. If the rest is only Go or Node code, the Mac job leaves out the Swift build and tests. The lists are in [`checks.yml`](.github/workflows/checks.yml); a file that is on neither gets the full run.

The [distribution guide](distribution/README.md) covers offline staging of a portable npm CLI and platform-specific binaries, plus separate opt-in Developer ID signing and verification. Staging does not publish anything.

[MIT](LICENSE) · [Upstream revisions and licenses](UPSTREAM.md) · [Bridge transport](packages/bridge/docs/routes.md)
