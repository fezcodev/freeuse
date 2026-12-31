import SwiftUI

struct HomePage: View {
    @Bindable var model: Model

    var body: some View {
        let crowded = model.needsPermission
        VStack(spacing: 0) {
            Emblem(model: model, size: crowded ? 72 : 92)
            Text(model.headline).font(.system(size: 31, weight: .bold)).contentTransition(.numericText()).padding(.top, 10)
                .accessibilityAddTraits(.isHeader)
            Text(model.detail).font(.system(size: 15)).foregroundStyle(.secondary).monospacedDigit().padding(.top, 5)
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
                HStack(spacing: 14) { browser; macApps }
            }
            .opacity(model.paused || !model.serverUp ? 0.72 : 1)
            footer.padding(.top, 16)
        }
        .padding(.horizontal, 40).padding(.top, crowded ? 2 : 22).padding(.bottom, 18)
    }

    @ViewBuilder private var control: some View {
        if !model.serverUp {
            HStack(spacing: 10) {
                Button("Start FreeUse") { model.serverUp = true }.buttonStyle(PillStyle())
                Button("Show Log") {}.buttonStyle(SegmentStyle()).frame(height: 40).padding(.horizontal, 4).glass()
            }
        } else if model.paused {
            HStack(spacing: 10) {
                Button { model.resume() } label: { Label("Resume", systemImage: "play.fill") }.buttonStyle(PillStyle())
                if model.pause != .forever {
                    Button("Stay Paused") { model.pauseFor(minutes: nil) }.buttonStyle(SegmentStyle()).frame(height: 40).padding(.horizontal, 4).glass()
                }
            }
        } else {
            HStack(spacing: 1) {
                Label("Pause", systemImage: "pause.fill").font(.system(size: 13, weight: .semibold)).padding(.leading, 14).padding(.trailing, 8)
                Rectangle().fill(.primary.opacity(0.14)).frame(width: 1, height: 16).padding(.trailing, 3)
                Button("15 min") { model.pauseFor(minutes: 15) }.accessibilityLabel("Pause for 15 minutes")
                Button("1 hour") { model.pauseFor(minutes: 60) }.accessibilityLabel("Pause for 1 hour")
                Button("Until I resume") { model.pauseFor(minutes: nil) }.accessibilityLabel("Pause until I resume")
            }
            .buttonStyle(SegmentStyle())
            .padding(4)
            .glass()
        }
    }

    private var browser: some View {
        AccessCard(symbol: "globe", title: "Browser", on: $model.browserOn, compact: model.needsPermission,
                   detail: model.browserOn ? "Tabs in Brave, on any site" : "Agents can’t use any tab") {
            if model.browserOn && model.serverUp {
                HStack(spacing: 6) { Circle().fill(Brand.good).frame(width: 7, height: 7); Text("Connected") }
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
            }
        }
    }

    private var macApps: some View {
        AccessCard(symbol: "macwindow.on.rectangle", title: "Mac apps", on: $model.appsOn, compact: model.needsPermission,
                   detail: !model.appsOn ? "Agents can’t use any app" : model.needsPermission ? "Needs your permission" : model.apps.isEmpty ? "None allowed yet" : "Only the \(model.apps.count) you allow",
                   detailColor: model.needsPermission ? Brand.warn : .secondary) {
            Button { model.place = .apps } label: {
                HStack(spacing: 7) {
                    if model.apps.isEmpty { Text("Choose").font(.system(size: 13, weight: .medium)) } else { IconRow(apps: model.apps, size: 34, limit: 4) }
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(.tertiary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityLabel("\(model.apps.count) apps allowed. Show them.")
        }
    }

    private var footer: some View {
        Button { model.place = .settings } label: {
            HStack(spacing: 6) {
                let fine = model.missing.isEmpty && model.serverUp
                Image(systemName: fine ? "checkmark.circle.fill" : "exclamationmark.circle.fill").foregroundStyle(fine ? Brand.good : Brand.warn)
                Text(fine ? "Permissions and server are fine" : model.serverUp ? "Server is running. \(model.missing.count == 2 ? "Two permissions are" : "One permission is") missing." : "The server has stopped")
            }
            .font(.system(size: 12)).foregroundStyle(.secondary).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

struct AccessCard<Extra: View>: View {
    let symbol: String, title: String
    @Binding var on: Bool
    var compact = false
    let detail: String
    var detailColor: Color = .secondary
    @ViewBuilder let extra: Extra

    var body: some View {
        let toggle = Toggle(title, isOn: $on.animation(.snappy)).labelsHidden().toggleStyle(.switch)
        let disc = Disc(symbol: symbol, color: on ? .accentColor : .secondary, size: compact ? 44 : 50)
        let words = VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: compact ? 16 : 19, weight: .bold))
            Text(detail).font(.system(size: compact ? 13 : 14)).foregroundStyle(detailColor)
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
