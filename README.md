# FreeUse

Browser and desktop control for AI agents. One MCP server exposes the native tools over stdio, SSH, or authenticated HTTP. Run it on the machine with the browser or desktop; the agent can be elsewhere.

**Development preview.** Start with an unpacked Brave extension on Linux or macOS. There is no Chrome Web Store item, public npm release, or signed Mac installer. FreeUse uses a separate native host and socket directory from Open Browser Use. It does not sign you in or modify a running bridge, and installs a service only if you turn on [apps on a locked Mac](#apps-on-a-locked-mac).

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
  - **Failed calls:** A call that did not do what was asked has `isError: true`. Its first text says in plain words what failed, whether it may have taken effect anyway, and what to do next if that is known. After that comes the browser's own answer, which is also in `structuredContent`, or the reason why no answer came. FreeUse never repeats a call by itself.
    - A page that can't be loaded is a failed call, for `navigate`, `open_tab` and `Page.navigate` through `cdp`. An error page that the site itself sends, such as a 404, is a page like any other, and a download also counts as done. If `open_tab` fails only at loading, the new tab stays open, and the result has its id.
    - JavaScript that throws is not a failed call: `isError` stays `false`, and the result has `exceptionDetails`.
    - `wait_load` fails when the page isn't ready in time, and gives its `readyState`. The page may be usable all the same.
    - `run_action_plan` stops at the first line that fails, and returns the steps up to that one.
    - After a failed `claim_tab` no tab is the current one, so a call without `tab_id` can't reach the wrong tab.
  - **Iframes of other sites:** A page and its scripts can't see into an iframe of another site, such as a booking form, a payment step or an embedded editor. `page_info` with `frames: true` lists these iframes, also nested ones, as `frames: [{id, url}]` beside the text. `cdp` with such an id as `frame_id` sends its command into that iframe.
    - Scripts run inside the iframe. Mouse coordinates count from its own top left corner, as `getBoundingClientRect` gives them there, also when the page is scrolled or the iframe is nested. Scroll the target into view in the iframe first. Such a click also goes through anything that the page shows on top of the iframe.
    - Click or focus a field before you type into it. Text for an iframe without the focus is lost.
    - Screenshots and other commands for the whole tab go to the page, without `frame_id`.
    - An id stands for one loaded document. Once the iframe has loaded again or is gone, the call fails and nothing is sent. List the iframes again for the new ids.
    - Iframes of the page's own site are not in the list. Scripts in the page reach them through `contentDocument` if they share its origin, and otherwise through `Page.getFrameTree` and `Page.createIsolatedWorld`, as before. Iframes of other extensions and of the browser are left out too.
    - Nothing attaches to an iframe until an agent asks for the list. In action plans, use `page-info --frames` and `cdp --frame-id ID`.
  - **Idle tabs:** FreeUse keeps a background tab visible to its page while an agent uses it: from the first mouse or key command on, or with `autoFocusEmulation: true` from `open_tab` and `claim_tab` on. After about 5 minutes without a call on that tab, also when the agent is gone, the page counts as hidden again. Its timers slow down, and animations and muted videos stop. Downloads, sound and form entries stay. The next call makes the page visible again first; some sites then load their data again. To keep a page working while no calls come, the agent sends `Emulation.setFocusEmulationEnabled` with `enabled: true` through `cdp` itself. That tab then stays awake until `close_tab` or `finalize_tabs`, even if the agent dies.
- **Mac apps:** Build with `npm run build` (macOS 14+, Swift 6.2). The engine is `.build/FreeUse.app`; start it only from inside that folder, because macOS lets just one process of a bare executable take screenshots. It never hands calls to an installed Open Computer Use. For an app-only config use `node bin/freeuse.mjs setup --config ~/.config/freeuse/apps.json --desktop-only --allow com.apple.calculator`. For a combined config omit `--desktop-only` and repeat the same allowlist on both setup runs. Then install [the FreeUse app](#the-freeuse-app-for-macos), which leads through the two permissions that macOS asks for. While the Mac is locked, FreeUse can't use apps, unless you [turn that on](#apps-on-a-locked-mac). Several agents can take screenshots at the same time, also of the same app. If macOS delivers no picture within 5 s, the result says so and still has the tree. Upstream desktop actions can change focus or move the pointer. If an app has several windows, `list_windows` names them, and `window_id` in `get_app_state` and `query` picks one. `scroll` also works in background windows. If nothing moved, or FreeUse could not check it, the result says so. Some apps, such as Brave, do not scroll a window that was already covered at the first look. For a series of keys, pass `read_back: false` to `press_key`: each call then returns only `ok`, without tree or screenshot. Check the result with `get_app_state` after the last key.
- **Several tabs at once:** Calls to `navigate`, `wait_load`, `page_info` and `cdp` that name different tabs with `tab_id` run side by side, up to 6 per session. Navigations to one site are limited to 3 at once, and to one URL to 1. Calls on one tab keep their order. The timeouts of parallel `wait_load` calls run one after another, so a page that never loads can take about a minute to fail. Every other call runs alone, including `cdp` methods that reach beyond the tab, such as `Target.*` or cookies.

## The FreeUse app for macOS

One window and an icon in the menu bar: pause and resume agents, choose the apps they may use, turn the browser, Mac apps, the agent cursor and Agent Display on or off, and see permissions, server and log.

```sh
npm run build
node bin/freeuse.mjs app --config ~/.config/freeuse/config.json
```

The second command puts `FreeUse.app` into `/Applications`, or into `~/Applications` if you can't write there, and links it to that configuration. Run it again after an update, or after moving the checkout. It replaces only FreeUse's own app, and brings a running one back in the menu bar.

- **Permissions:** Press **Allow** in the app. It opens System Settings and shows what to do there. The permissions belong to the engine, `.build/FreeUse.app`, and not to the app, the terminal or Node.js. So a new version of the app or the server keeps them. With the default ad hoc signature, a new build of the engine loses both. `make` therefore builds it again only if its source has changed. To keep the permissions also then, build with `CODESIGN_IDENTITY="certificate name" npm run build`; a self-made code signing certificate is enough. Remove `.build/FreeUse.app` first when you change the certificate.
- **Who can change access:** only somebody at the Mac. Whatever gives agents more needs Touch ID or the password: resuming, allowing an app, and turning on the browser, Mac apps or Agent Display. Pausing and taking away take effect at once. Only [apps on a locked Mac](#apps-on-a-locked-mac) also needs the password to be turned off, because that removes parts of the system; to stop agents there at once, pause them. Agents can't use the FreeUse app, and no MCP or HTTP call changes these settings.
- **Menu bar icon:** With it, the app opens at login. Turn it off in Settings, or drag it out of the menu bar with ⌘ held down. Open FreeUse again to get its window back.
- **Quitting** the app does not stop agents. Pause does.

The app changes the configuration file, and a running server follows it with the next call. It starts `bin/freeuse.mjs` for this, over a pipe that only the app has. If a LaunchAgent runs `serve` with the same configuration, the app also finds its log and can start it.

## Apps on a locked Mac

Off by default. When it is on, an agent can use the allowed apps while the Mac is locked: FreeUse unlocks the screen behind a shield that covers every display, and locks it again when the agent's turn ends, 30 s after its last call, or as soon as someone moves the mouse or presses a key. After that, agents have to wait until you have logged in. One agent at a time can use the locked Mac. After a restart, nothing works until you have logged in once.

It needs a certificate from Apple in your keychain; a free "Apple Development" one is meant to be enough. Build the engine with it, this time and every later time:

```sh
make desktop LOCKED_USE=1 CODESIGN_IDENTITY="Apple Development: …"
```

Then turn on **Use apps while the Mac is locked** in the settings of the FreeUse app, or use the commands. macOS asks for an administrator's password, also to turn it off.

```sh
node bin/freeuse.mjs locked-use enable
node bin/freeuse.mjs locked-use status
node bin/freeuse.mjs locked-use disable   # removes everything again
```

Turning it on installs a system service and a lock screen plug-in, and adds the plug-in in front of the normal password entry, which stays. Then allow **FreeUse Guardian**, which draws the shield and watches the mouse and keyboard, under Accessibility and Input Monitoring. Without your password, no agent can turn it on, and no MCP tool does. It refuses while Locked Use of Open Computer Use is installed; remove that first.

The plug-in alone can't open the Mac. macOS takes a plug-in that has gone missing as a yes, for instance after an update. So a second rule stands in front of it that says no, and the service lifts it only for the seconds of an agent's unlock. Delete the plug-in's files only after its rules, as `disable` does.

A new build does not replace the installed parts. When the app or `status` says that they differ, turn it off and on again. Before you renew the certificate, turn it off; then renew, build, and turn it on.

If the shield ever stays, type your password and press Return although you see nothing, wait 10 s, and log in. If your password ever fails to unlock the screen, restart the Mac: the login window after a restart does not use the plug-in. If you can't get to the Mac, `sudo "/Library/Application Support/FreeUse/LockedUse/OCULockInstaller" recover` does the same as `disable` over SSH. If that fails too, this removes the parts by hand, and leaves the entries of other programs in the login rule:

```sh
security authorizationdb read system.login.screensaver > ~/rule.plist
i=$(plutil -extract rule json -o - ~/rule.plist | tr , '\n' | grep -n com.fezcodev.freeuse | cut -d: -f1)
[ -z "$i" ] || { plutil -remove rule.$((i - 1)) ~/rule.plist && sudo security authorizationdb write system.login.screensaver < ~/rule.plist; }
for right in remote mechanism gate; do sudo security authorizationdb remove com.fezcodev.freeuse.locked-use.$right; done
sudo launchctl bootout system/com.fezcodev.freeuse.locked-use.broker
sudo rm -rf "/Library/Application Support/FreeUse" /Library/Security/SecurityAgentPlugins/FreeUseLockAuth.bundle /Library/LaunchDaemons/com.fezcodev.freeuse.locked-use.broker.plist
```

**A hostile program under your account can defeat the shield.** While an agent uses the locked Mac, such a program can keep it open without the shield, by ending or freezing FreeUse's processes again and again. Anyone who stands there then gets in without your password. The locks above help when a part crashes, not against a program that keeps at it. Somebody who only stands at the locked Mac did not get in, in any test.

**The allowlist is weaker here.** The service checks that FreeUse's signed engine asks, not who started the engine. So any program that runs under your account can use the engine on the locked Mac, also for apps that your allowlist leaves out.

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
