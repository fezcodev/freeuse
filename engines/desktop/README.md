# FreeUse desktop: macOS background contract

FreeUse runs the macOS tools in the local engine, not an installed Open Computer Use app agent. Grant Accessibility and, for screenshots, Screen Recording to the actual host as appropriate. The engine does not install anything or grant permission. The bridge's app allowlist and pause checks still apply.

## What the engine will do

- `get_app_state`, `query` and action read-back address running apps only. A missing window is an error, not a request to reopen, unhide, unminimize, activate or raise it. Covered or other-Space windows can still be read when macOS supplies their contents. `list_apps` can include recent, non-running apps; it is not a list of launch targets.
- Only in-place observation is supported. `window_placement=agent_display` and `restore` are refused even with upstream virtual display configuration. No Space switch or synthetic key-window activation is attempted. The optional drawn cursor is off unless `OPEN_COMPUTER_USE_VISUAL_CURSOR=1`; it is not the system pointer.
- Use `query` or snapshot indexes for controls. Clicks prefer accessibility operations, then process-directed events where applicable. `click_method=accessibility` never falls back to a pointer event. `app_post`, `sky_click`, scroll and drag stay targeted; no global event tap, pointer recovery or global mouse release is available. `click_method=global` is invalid. Neither `OPEN_COMPUTER_USE_ALLOW_GLOBAL_POINTER_FALLBACKS` nor `OPEN_COMPUTER_USE_STRICT_BACKGROUND=0` can relax this policy.
- Input refuses hidden apps and detected minimized windows. Window/sheet indexes, known text-focus and open targets are not click shortcuts. Use `set_value` on an editable control or `type_text` with an existing insertion point. Secondary actions are restricted to press, confirm, pick, show menu, increment/decrement and page scroll; raw AX names do not bypass this check. Command/control chords are restricted to common editing keys. `sky_key` requires the app's own focused window to already match the target.

These are delivery constraints, **not a sandbox for the target app**. A permitted button, menu item, shortcut, drag or unclassified pixel can still make the app itself show a dialog, open a document, change focus or launch another app. Use observation only when that risk is unacceptable. PID events can be ignored or reach a different control if state changes. Chromium/Electron in particular may ignore input without synthetic focus. Window-server drags, such as moving windows or Finder drag-and-drop, are unsupported. Re-read state rather than retrying blindly. An action can succeed even when subsequent read-back fails.

## Optional local OCR

Set `OPEN_COMPUTER_USE_VISION_OCR=1` in the engine's environment before starting it. With both AX and screenshots requested and at most five rendered window lines (before menus), Apple Vision reads the existing encoded window screenshot locally. This includes full action read-backs. No additional capture, external service, OCR index, hit target or automatic click is created. `query`, AX-only and screenshot-only observations skip OCR.

The labeled text is untrusted and may contain sensitive screen content. It goes to the caller like other tool output. Recognition uses fast mode, up to 80 lines and `text_limit` characters (hard cap 4,000). It adds latency, can misread text and is silently omitted on failure or no result.

## Scoped native tests

On macOS 14+ with Swift 6.2, from `engines/desktop`:

```sh
swift test --filter 'BackgroundPolicyTests|VirtualDisplayConfigTests|SelectiveObservationTests'
```

These tests need no live target. The imported opt-in live experiments can deliberately manipulate windows and are not part of this check.
