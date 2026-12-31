import SwiftUI

struct HomePage: View {
    let model: Model

    var body: some View {
        let crowded = model.needsPermission && !model.paused && model.serverUp
        VStack(spacing: 0) {
            Emblem(model: model, size: crowded ? 72 : 92)
            Text(model.headline).font(.system(size: 31, weight: .bold)).contentTransition(.opacity).padding(.top, 10)
                .accessibilityAddTraits(.isHeader)
            Text(model.detail).font(.system(size: 15)).foregroundStyle(.secondary).monospacedDigit().multilineTextAlignment(.center).padding(.top, 5)
            control.padding(.top, crowded ? 16 : 22)
            Spacer(minLength: 18)
            if crowded {
                VStack(spacing: 10) {
                    ForEach(Permission.allCases) { PermissionCard(model: model, permission: $0, compact: true) }
                }
                .padding(.bottom, 14)
            }
            VStack(alignment: .leading, spacing: 9) {
                if model.paused { Text("When you resume").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary).padding(.leading, 6) }
                HStack(spacing: 14) { browser(crowded); macApps(crowded) }
            }
            .opacity(model.paused || !model.serverUp ? 0.72 : 1)
            footer.padding(.top, 16)
        }
        .padding(.horizontal, 40).padding(.top, crowded ? 2 : 22).padding(.bottom, 18)
    }

    @ViewBuilder private var control: some View {
        if !model.serverUp {
            HStack(spacing: 10) {
                if model.status?.service != nil && model.server?.state == .stopped {
                    Button(model.starting ? "Starting…" : "Start FreeUse") { model.start() }.buttonStyle(PillStyle()).disabled(model.starting)
                }
                if model.status?.log != nil {
                    Button("Show Log") { model.showLog() }.buttonStyle(SegmentStyle()).frame(height: 40).padding(.horizontal, 4).glass()
                }
            }
        } else if model.paused {
            HStack(spacing: 10) {
                Button { model.change(.resume) } label: { Label("Resume", systemImage: "play.fill") }.buttonStyle(PillStyle())
                if model.pause != .forever {
                    Button("Stay Paused") { model.change(.pause(minutes: nil)) }.buttonStyle(SegmentStyle()).frame(height: 40).padding(.horizontal, 4).glass()
                }
            }
        } else {
            HStack(spacing: 1) {
                Label("Pause", systemImage: "pause.fill").font(.system(size: 13, weight: .semibold)).padding(.leading, 14).padding(.trailing, 8)
                Rectangle().fill(.primary.opacity(0.14)).frame(width: 1, height: 16).padding(.trailing, 3)
                Button("15 min") { model.change(.pause(minutes: 15)) }.accessibilityLabel("Pause for 15 minutes")
                Button("1 hour") { model.change(.pause(minutes: 60)) }.accessibilityLabel("Pause for 1 hour")
                Button("Until I resume") { model.change(.pause(minutes: nil)) }.accessibilityLabel("Pause until I resume")
            }
            .buttonStyle(SegmentStyle())
            .padding(4)
            .glass()
        }
    }

    private func browser(_ compact: Bool) -> some View {
        let lost = model.browserOn && model.browserConnected == false
        return AccessCard(symbol: "globe", title: "Browser", on: model.browserOn, set: { model.change(.browser($0)) }, compact: compact, ready: model.hasBrowser,
                   detail: !model.browserOn ? "Agents can’t use any tab" : lost ? "Open \(model.browserName) to connect it" : "Tabs in \(model.browserName), on any site",
                   detailColor: lost ? Brand.warn : .secondary) {
            if model.browserOn && model.serverUp && model.browserConnected == true {
                HStack(spacing: 6) { Circle().fill(Brand.good).frame(width: 7, height: 7); Text("Connected") }
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
            }
        }
    }

    private func macApps(_ compact: Bool) -> some View {
        AccessCard(symbol: "macwindow.on.rectangle", title: "Mac apps", on: model.macAppsOn, set: { model.change(.macApps($0)) }, compact: compact, ready: model.hasMacApps,
                   detail: !model.macAppsOn ? "Agents can’t use any app" : model.needsPermission ? "Needs your permission" : model.apps.isEmpty ? "None allowed yet" : model.apps.count == 1 ? "Only \(model.apps[0].name)" : "Only the \(model.apps.count) you allow",
                   detailColor: model.needsPermission ? Brand.warn : .secondary) {
            Button { model.place = .apps } label: {
                HStack(spacing: 7) {
                    if model.apps.isEmpty { Text("Choose").font(.system(size: 13, weight: .medium)) } else { IconRow(apps: model.apps, size: 34, limit: 4) }
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(.tertiary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityLabel("Allowed apps: \(model.apps.count). Show them.")
        }
    }

    private var footer: some View {
        Button { model.place = .settings } label: {
            HStack(spacing: 6) {
                let missing = model.needsPermission ? model.missing.count : 0
                let fine = missing == 0 && model.serverUp
                Image(systemName: fine ? "checkmark.circle.fill" : "exclamationmark.circle.fill").foregroundStyle(fine ? Brand.good : Brand.warn)
                Text(fine ? (model.macAppsOn ? "Permissions and server are fine" : "Server is fine") : model.serverUp ? "Server is running. \(missing == 2 ? "Two permissions are" : "One permission is") missing." : "The server doesn’t answer")
            }
            .font(.system(size: 12)).foregroundStyle(.secondary).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityHint("Opens Settings")
    }
}

/// Something keeps FreeUse from showing anything else.
struct TroublePage: View {
    let model: Model
    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: Brand.icon(92)).saturation(0.12).padding(17).accessibilityHidden(true)
            Text(model.headline).font(.system(size: 31, weight: .bold)).padding(.top, 10).accessibilityAddTraits(.isHeader)
            Text(model.detail).font(.system(size: 15)).foregroundStyle(.secondary).padding(.top, 5)
            if model.trouble == .settings, let config = Helper.link?.config {
                Button("Show the File") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: config)]) }.buttonStyle(PillStyle()).padding(.top, 22)
            } else {
                let command = "node bin/freeuse.mjs app --config \(Helper.link?.config ?? "~/.config/freeuse/config.json")"
                HStack(spacing: 12) {
                    Text(command).font(.system(size: 13, design: .monospaced)).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                    Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(command, forType: .string) }.controlSize(.large)
                }
                .padding(.leading, 18).padding(.trailing, 10).frame(height: 52).card(16).padding(.top, 24)
            }
        }
        .padding(.horizontal, 60).padding(.bottom, 60)
    }
}

struct AccessCard<Extra: View>: View {
    let symbol: String, title: String
    let on: Bool
    let set: (Bool) -> Void
    var compact = false
    /// Off in FreeUse's own configuration, which only `freeuse setup` writes.
    var ready = true
    let detail: String
    var detailColor: Color = .secondary
    @ViewBuilder let extra: Extra

    var body: some View {
        let toggle = Toggle(title, isOn: Binding(get: { on }, set: set)).labelsHidden().toggleStyle(.switch).disabled(!ready)
        let disc = Disc(symbol: symbol, color: on ? .accentColor : .secondary, size: compact ? 44 : 50)
        let words = VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: compact ? 16 : 19, weight: .bold))
            Text(ready ? detail : "Not set up on this Mac").font(.system(size: compact ? 13 : 14)).foregroundStyle(ready ? detailColor : .secondary)
        }
        SwiftUI.Group {
            if compact {
                HStack(spacing: 14) { disc; words; Spacer(minLength: 0); toggle }.padding(.horizontal, 18).frame(height: 82)
            } else {
                VStack(spacing: 0) {
                    HStack(alignment: .top) { disc; Spacer(); toggle.controlSize(.large) }
                    Spacer(minLength: 0)
                    HStack(alignment: .bottom) { words; Spacer(minLength: 4); extra }
                }
                .padding(20).frame(height: 168)
            }
        }
        .card()
    }
}
