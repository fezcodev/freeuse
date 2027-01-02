# Source lineage

FreeUse imports runtime sources from three MIT projects. Each import is a Git subtree merge with the history of the paths below. The second parent holds the filtered history at its original paths; commit IDs change when filtering, and signatures on the rewritten commits are not preserved. The links give the exact original revisions.

| Directory | Source revision | Included paths besides LICENSE |
| --- | --- | --- |
| [engines/desktop](engines/desktop/LICENSE) | [iFurySt/open-computer-use v1.1.6](https://github.com/iFurySt/open-computer-use/tree/e6eafda7804b25026f52e0a3d4e15302878e986b) | Package.swift, Package.resolved, apps, packages, assets, experiments/{LockedUse,CursorMotion,StandaloneCursor}, [third-party notices](engines/desktop/THIRD_PARTY_NOTICES.md) |
| [engines/browser](engines/browser/LICENSE) | [iFurySt/open-browser-use v1.1.0](https://github.com/iFurySt/open-browser-use/tree/4a6373e63d40eaf74ed1d5b691e9054441529724) | go.mod, go.sum, apps/chrome-extension, cmd, internal, packages/open-browser-use-go |
| [packages/bridge](packages/bridge/LICENSE) | [fezcodev/computer-use-bridge 2.2.0](https://github.com/fezcodev/computer-use-bridge/tree/bb169c9f0d1460fed792d400c677285d6aed6d03) | package.json, bin, src, dev, docs/routes.md |

Not imported, but FreeUse's own: `apps/mac`, `bin`, `cli`, `distribution` and `test`. The app in `apps/mac` replaces two imported parts. The menu bar menu of computer-use-bridge (`src/menubar` and its `menubar` command) is removed. The permission window of Open Computer Use (`PermissionOnboardingApp.swift`) stays in the engine, but FreeUse's engine opens the FreeUse app instead when that is installed.

FreeUse's own Locked Use, which uses apps on a locked Mac, is built from `engines/desktop/experiments/LockedUse` and differs from upstream in these points:

- **Names:** its own identifiers, folders, service, plug-in and login rule, so that it never touches an installed Open Computer Use. The installer refuses while Locked Use of Open Computer Use is present.
- **One looser check:** the lock screen plug-in accepts the service with an Apple Development certificate, and not only with a Developer ID. Name, team, hardened runtime, library validation and the refusal of debuggable code are unchanged. Each build with `LOCKED_USE=1` runs these cases (`engines/desktop/scripts/locked-use.sh`).
- **A gate in front of the plug-in:** upstream's login rule asks only the plug-in. macOS takes a missing plug-in as a yes, and then any password opens the Mac (seen on macOS 26.7.3 and 27.0.1). FreeUse's rule also needs a second entry that stands on "deny". The service sets it to "allow" once both guards shield the screen, and back as soon as the permit is used.
- **Dead guards:** the service locks the Mac itself when both guard processes die. If the screen is still open 5 s after a relock began, it first ends the engine and the guards, which may be frozen. This is for crashes: a hostile program of the same user can still keep the screen open, as README says. A dead guard no longer blocks later use or removal.
- **A release without its press:** upstream's guards stop everything when they see only the release of their own Return key, which happened in about 1 of 15 unlocks and kept agents out until the next login. FreeUse's guards accept it once, with their secret tag.
- **A lost release:** taken over from upstream ([#230](https://github.com/iFurySt/open-computer-use/pull/230), ca2ec658). If the connection breaks while the service tells the guard to take the shield away, the guard gets that message again when it reconnects.
- **USB devices of a woken display:** the guards end the turn on any change of the input devices, and some displays drop their USB hub for a second after they wake. After waking an external display, FreeUse waits 3 to 6 s for the devices before it asks for the unlock. Upstream's open [#257](https://github.com/iFurySt/open-computer-use/pull/257) lets the guards go on instead; they would then no longer lock when somebody plugs in or unplugs a keyboard.
- **Removal:** takes out only FreeUse's own entry if another program has changed the login rule since. It also works with a damaged plug-in. A failed installation removes itself.
- **One engine for each session:** the engine is its own client, instead of a shared app agent.
- **Left out:** the upstream build scripts, and the commands `certify`, `settings` and `recover`; `disable` does the work of `recover`.

Taken over from Open Computer Use since then, as single changes of its macOS engine, without upstream's notes, scripts, Linux and Windows parts:

| Change | Source commit | What it does here |
| --- | --- | --- |
| [#112](https://github.com/iFurySt/open-computer-use/pull/112) | d02fe908 | Says when a window lies outside every display |
| [#124](https://github.com/iFurySt/open-computer-use/pull/124) | 5081057a | `list_windows`, and `window_id` in `get_app_state` |
| [#201](https://github.com/iFurySt/open-computer-use/pull/201) | 29acb120 | One list of the errors that prove that a write did nothing |
| [#212](https://github.com/iFurySt/open-computer-use/pull/212) | ac8eb39c | `scroll` without an element. FreeUse's own part: the event names its window and comes before macOS's own page action, which moves native scroll areas the wrong way. Each page gets its own event, and the result says so when nothing moved or FreeUse could not check it. Left out: its continuous mode, because native windows lost such scrolls or jumped several pages, and line scrolling worked in every app tried |

Keep these notices with redistributed source. Upstream release automation, developer instructions, reference captures, and credentials are not part of the import. Review future updates as individual changes against the linked revisions. Do not pull entire upstream trees or replace the FreeUse build or release configuration.
