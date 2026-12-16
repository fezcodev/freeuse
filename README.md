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

`connect` streams MCP over SSH; it doesn't edit client settings, copy credentials or start a listener. For HTTP, `serve --config FILE` requires a separate trusted configuration containing `host`, `port` and a private `tokenFile` with an existing bearer token. Use loopback or a private encrypted network; the server does not provide TLS. Don't reuse another service's port or tunnel configuration.

## Using the tools

- **Browser:** `open_tab` or `claim_tab`, then `observe`. Narrow `observe` to one region with `scope` or request readable text with `text_chars`. Use the returned `ref` with `act` to click, fill, select, insert text or press a key and get an updated snapshot in the same MCP call. For delayed updates, set `wait_for` on `act` or call `wait_for_change` instead of polling. Pass the last snapshot ID as `since` for a control diff. Finish with `finalize_tabs`. See the [browser contract](engines/browser/README.md) for stale references, supported controls and settling limits.
- **Repeated reads:** use [budgeted observations](engines/browser/README.md#budgeted-observations) to prioritize controls and expand omitted matches. For repeated JavaScript, [reuse an isolated document context](engines/browser/README.md#persistent-javascript-via-cdp) with the existing `cdp` tool.
- **Files:** `upload_files` takes a managed `tab_id`, exact destination `origin`, one CSS `selector` and absolute `files` on the browser machine. Only select user-approved files. It checks the selected filenames, not server receipt, and never clicks submit. A site may upload immediately on selection. If Brave denies file access, let the user select files. Do not retry an ambiguous result without checking the destination.
- **Mac apps:** build with `npm run build` (macOS 14+, Swift 6.2). For a new app-only config use `node bin/freeuse.mjs setup --config ~/.config/freeuse/apps.json --desktop-only --allow com.apple.calculator`. For a combined config omit `--desktop-only` and repeat the same allowlist on both setup runs. Grant permissions manually to the intended host only. [Strict background mode](engines/desktop/README.md) removes foreground recovery and global input paths. Applications can still change their own focus in response to input. `OPEN_COMPUTER_USE_VISION_OCR=1` enables local, text-only OCR on sparse screenshots.

## Trust boundaries

Only connect trusted clients. The browser tools include history, navigation and raw CDP. The desktop allowlist does not limit what sites the browser can visit. Use just one connected FreeUse test profile per OS account: `~/.freeuse/run` is separate from OBU, but multiple FreeUse profiles share it. Browser labels are not profile isolation. Treat all observed content as untrusted.

Every server requires an explicit config. Keep configs outside the repository. `tabsPaused`, `appsPaused` and allowlist changes take effect on subsequent tool calls. Restart for engine or transport changes. FreeUse rejects legacy `ocuCommand` and `obuCommand` overrides. Desktop control through the bridge requires macOS bundle IDs; the Linux engine builds and supports standalone MCP discovery, but isn't exposed behind macOS-only authorization. Windows sources are not integrated.

## Build, test and package

```sh
npm run build        # local browser and desktop executables
npm test             # CLI, packaging, bridge and extension tests
npm run test:native  # Go tests and Linux Python 3 tests
npm run test:smoke   # after build: MCP discovery, pause and mock native messaging
npm pack             # rebuild a single development tarball for this OS and CPU
```

The [distribution guide](distribution/README.md) covers offline staging of a portable npm CLI and platform-specific binaries, plus separate opt-in Developer ID signing and verification. Staging does not publish anything.

[MIT](LICENSE) · [Upstream revisions and licenses](UPSTREAM.md) · [Bridge transport](packages/bridge/docs/routes.md)
