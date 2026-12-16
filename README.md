# FreeUse

Run browser and desktop tools behind one MCP server, locally over stdio or remotely over authenticated HTTP. FreeUse builds the native engines from this checkout. It does not install a global bridge, register a browser extension, or modify an existing service.

**Development preview.** The browser engine and transport can be exercised without a GUI. Controlling tabs requires a compatible Open Browser Use extension and native messaging host already connected on the target. There is no FreeUse store extension, signed Mac app, or public npm release yet.

## Try it from source

Use Node.js 20+, npm, Make, and Go 1.25.10 or newer. On macOS, a full build also needs macOS 14+ and Swift 6.2. Run from the repository root:

```sh
make browser
node bin/freeuse.mjs doctor --config examples/browser.json
```

`doctor` checks the policy and local executable paths, not browser connectivity, desktop permissions, or HTTP readiness. To connect an MCP client, give it the **absolute paths** to the CLI and a trusted configuration file:

```json
{
  "mcpServers": {
    "freeuse": {
      "command": "node",
      "args": ["/path/to/freeuse/bin/freeuse.mjs", "mcp", "--config", "/path/to/freeuse/examples/browser.json"]
    }
  }
}
```

The [example](examples/browser.json) enables **browser control only**. It is not read-only: the browser tools include navigation, history and CDP. Use a dedicated test profile. The browser connection is determined by the native host, not isolated by the `browser` label. Only connect trusted clients.

## Build and test

```sh
npm run build        # native browser and desktop binaries in .build/
npm test             # CLI, bridge and extension tests; no native build required
npm run test:native  # Go tests, plus Python 3 runtime tests on Linux
npm run test:smoke   # after a full build: MCP discovery and live pause, no GUI actions
npm pack             # rebuild and bundle a local, platform-specific development tarball
```

No npm dependency installation is needed. The tarball contains the CLI, bridge runtime, license notices, example config and the two binaries for the build machine. Use only on the same OS and architecture. It does not install the browser extension or grant operating system permissions.

## Configuration and boundaries

- `mcp --config FILE` uses stdio. `serve --config FILE` uses the bridge's HTTP transport, requiring `host`, `port` and a private `tokenFile` in an existing trusted configuration. Use loopback or a private encrypted network; the server does not provide TLS. Do not point a development instance at a running service's port or reuse its tunnel settings.
- Both commands require an explicit config. Use a separate local file outside the repository. Legacy `ocuCommand` and `obuCommand` overrides are rejected: FreeUse uses the binaries next to its own package, never global engines from `PATH`.
- Desktop control through the bridge is macOS-only, disabled by default, and requires an explicit `apps.allow` list of bundle IDs. The Linux desktop engine builds and supports standalone MCP discovery, but is not exposed through the macOS-specific authorization layer. Windows sources are included, not integrated.
- Live policy changes such as `tabsPaused: true` are checked on subsequent tool calls. Engine selection and transport changes require restarting the process. Never put credentials or machine-specific settings in a tracked file.

## Layout

| Path | Responsibility |
| --- | --- |
| `bin/freeuse.mjs` | CLI, local build selection, config preflight |
| `engines/browser/` | Browser CLI, extension and native messaging |
| `engines/desktop/` | Desktop runtimes and native libraries |
| `packages/bridge/` | MCP transport, session lifetime and app authorization |
| `test/` | CLI and cross-component smoke tests |

[MIT](LICENSE) · [Upstream revisions and licenses](UPSTREAM.md)
