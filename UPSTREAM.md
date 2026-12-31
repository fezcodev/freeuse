# Source lineage

FreeUse imports runtime sources from three MIT projects. Each import is a Git subtree merge with the history of the paths below. The second parent holds the filtered history at its original paths; commit IDs change when filtering, and signatures on the rewritten commits are not preserved. The links give the exact original revisions.

| Directory | Source revision | Included paths besides LICENSE |
| --- | --- | --- |
| [engines/desktop](engines/desktop/LICENSE) | [iFurySt/open-computer-use v1.1.6](https://github.com/iFurySt/open-computer-use/tree/e6eafda7804b25026f52e0a3d4e15302878e986b) | Package.swift, Package.resolved, apps, packages, assets, experiments/{LockedUse,CursorMotion,StandaloneCursor}, [third-party notices](engines/desktop/THIRD_PARTY_NOTICES.md) |
| [engines/browser](engines/browser/LICENSE) | [iFurySt/open-browser-use v1.1.0](https://github.com/iFurySt/open-browser-use/tree/4a6373e63d40eaf74ed1d5b691e9054441529724) | go.mod, go.sum, apps/chrome-extension, cmd, internal, packages/open-browser-use-go |
| [packages/bridge](packages/bridge/LICENSE) | [fezcodev/computer-use-bridge 2.2.0](https://github.com/fezcodev/computer-use-bridge/tree/bb169c9f0d1460fed792d400c677285d6aed6d03) | package.json, bin, src, dev, docs/routes.md |

Not imported, but FreeUse's own: `apps/mac`, `bin`, `cli`, `distribution` and `test`. The app in `apps/mac` replaces two imported parts. The menu bar menu of computer-use-bridge (`src/menubar` and its `menubar` command) is removed. The permission window of Open Computer Use (`PermissionOnboardingApp.swift`) stays in the engine, but FreeUse's engine opens the FreeUse app instead when that is installed.

Keep these notices with redistributed source. Upstream release automation, developer instructions, reference captures, and credentials are not part of the import. Review future updates as individual changes against the linked revisions. Do not pull entire upstream trees or replace the FreeUse build or release configuration.
