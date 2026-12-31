import SwiftUI

/// The alternative: one small panel is everything. It hangs from the menu bar icon, or stands alone as the window.
struct CompactPanel: View {
    @Bindable var model: Model
    var window = false
    var more = false

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                Image(nsImage: Brand.icon(48)).saturation(model.paused ? 0.12 : 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.headline).font(.system(size: 16, weight: .bold))
                    Text(model.paused ? "Nothing new can start" : model.activity).font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            if model.paused {
                Button { model.resume() } label: { Label("Resume", systemImage: "play.fill").frame(maxWidth: .infinity) }.buttonStyle(PillStyle(height: 36))
            } else {
                HStack(spacing: 7) {
                    Image(systemName: "pause.fill").font(.system(size: 13)).foregroundStyle(.secondary).padding(.horizontal, 4).accessibilityLabel("Pause for")
                    pause("15 min", 15); pause("1 hour", 60); pause("Until I resume", nil)
                }
            }
            VStack(spacing: 0) {
                row("globe", "Browser", $model.browserOn)
                Rectangle().fill(Brand.edge).frame(height: 1).padding(.leading, 56)
                row("macwindow.on.rectangle", "Mac apps", $model.appsOn)
                HStack(spacing: 7) {
                    ForEach(model.apps.prefix(6)) { Image(nsImage: $0.icon).resizable().frame(width: 34, height: 34) }
                    Image(systemName: "plus").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.accentColor).frame(width: 29, height: 29)
                        .overlay { Dashes(radius: 8, color: .accentColor.opacity(0.6)) }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12).padding(.bottom, 12)
            }
            .card(18)
            if more {
                VStack(spacing: 0) {
                    row("cursorarrow.motionlines", "Agent’s cursor", $model.cursor)
                    Rectangle().fill(Brand.edge).frame(height: 1).padding(.leading, 56)
                    row("display.2", "Agent Display", $model.agentDisplay)
                    Rectangle().fill(Brand.edge).frame(height: 1).padding(.leading, 56)
                    row("menubar.rectangle", "Show in the menu bar", $model.menuBarIcon)
                }
                .card(18)
            }
            HStack {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Brand.good)
                Text("Permissions and server are fine").foregroundStyle(.secondary)
                Spacer()
                Image(systemName: more ? "chevron.up" : "ellipsis").font(.system(size: 13, weight: .bold)).foregroundStyle(.secondary)
            }
            .font(.system(size: 12)).padding(.horizontal, 4)
        }
        .padding(16).frame(width: 348)
    }

    private func pause(_ title: String, _ minutes: Double?) -> some View {
        Button { model.pauseFor(minutes: minutes) } label: { Text(title).frame(maxWidth: .infinity) }
            .buttonStyle(.plain).font(.system(size: 12.5, weight: .medium)).frame(height: 32).background(Color.primary.opacity(0.08), in: .capsule)
    }

    private func row(_ symbol: String, _ title: String, _ on: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            Disc(symbol: symbol, color: on.wrappedValue ? .accentColor : .secondary, size: 32)
            Text(title).font(.system(size: 14, weight: .semibold))
            Spacer()
            Toggle(title, isOn: on).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
        .padding(.horizontal, 12).frame(height: 52)
    }
}
