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
            control.padding(.top, crowded ? 16 : 20)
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
        .padding(.horizontal, 40).padding(.top, crowded ? 2 : 14).padding(.bottom, 18)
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
        AccessCard(symbol: "globe", title: "Browser", on: $model.browserOn) {
            Text(model.browserOn ? "Tabs in Brave, on any site" : "Agents can’t use any tab")
        }
    }

    private var macApps: some View {
        AccessCard(symbol: "macwindow.on.rectangle", title: "Mac apps", on: $model.appsOn) {
            if !model.appsOn { Text("Agents can’t use any app") }
            else if model.needsPermission { Text("Waiting for your permission").foregroundStyle(Brand.warn) }
            else if model.apps.isEmpty { Button("Choose the first app") { model.place = .apps }.buttonStyle(.link) }
            else {
                Button { model.place = .apps } label: {
                    HStack(spacing: 8) {
                        Text("Only these \(model.apps.count)")
                        IconRow(apps: model.apps, size: 24)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.tertiary)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityLabel("\(model.apps.count) apps allowed. Show them.")
            }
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

struct AccessCard<Detail: View>: View {
    let symbol: String, title: String
    @Binding var on: Bool
    @ViewBuilder let detail: Detail

    var body: some View {
        HStack(spacing: 14) {
            Disc(symbol: symbol, color: on ? .accentColor : .secondary, size: 46)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 17, weight: .bold))
                detail.font(.system(size: 13)).foregroundStyle(.secondary).frame(height: 24)
            }
            Spacer(minLength: 0)
            Toggle(title, isOn: $on.animation(.snappy)).labelsHidden().toggleStyle(.switch)
        }
        .padding(.horizontal, 18).frame(height: 98)
        .card()
    }
}
