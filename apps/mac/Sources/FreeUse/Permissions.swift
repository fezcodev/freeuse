import SwiftUI

struct PermissionCard: View {
    let model: Model
    let permission: Permission
    var compact = false
    @State private var frame = CGRect.zero

    var body: some View {
        if model.guiding == permission {
            Button { model.allow(permission) } label: {
                Text("Finish in System Settings").font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).frame(height: compact ? 74 : 100)
                    .overlay { Dashes() }.contentShape(.rect)
            }
            .buttonStyle(.plain).transition(.opacity)
        } else {
            HStack(spacing: 16) {
                Disc(symbol: permission.symbol, size: compact ? 44 : 54)
                VStack(alignment: .leading, spacing: 3) {
                    Text(permission.title).font(.system(size: compact ? 16 : 19, weight: .bold))
                    Text(permission.why).font(.system(size: compact ? 13 : 14)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if model.granted.contains(permission) {
                    Chip(text: "Allowed", symbol: "checkmark").transition(.scale.combined(with: .opacity))
                } else {
                    Button("Allow") { model.allow(permission, from: frame) }
                        .buttonStyle(PillStyle(width: 96, height: compact ? 36 : 42))
                        .accessibilityLabel("Allow \(permission.title)")
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
                }
            }
            .padding(.horizontal, 20).frame(height: compact ? 74 : 100)
            .card()
        }
    }
}

struct WelcomePage: View {
    let model: Model
    var body: some View {
        let done = model.granted.count == Permission.allCases.count, picked = model.apps.count
        VStack(spacing: 0) {
            Image(nsImage: Brand.icon(112)).accessibilityHidden(true)
                .overlay(alignment: .bottomTrailing) {
                    if done {
                        Image(systemName: "checkmark").font(.system(size: 15, weight: .heavy)).foregroundStyle(.white).frame(width: 34, height: 34)
                            .background { Circle().fill(Brand.base); Circle().fill(Color.green.gradient).padding(2.5) }
                            .transition(.scale)
                    }
                }
            Text(done ? "FreeUse is ready" : "Let agents use your Mac").font(.system(size: 36, weight: .bold)).padding(.top, 14).accessibilityAddTraits(.isHeader)
            Text(done ? (picked == 0 ? "Now pick the apps that agents may use." : picked == 1 ? "Agents can use the app you allowed: \(model.apps[0].name)." : "Agents can use the \(picked) apps you allowed.") + "\nYou can change this at any time." : "FreeUse needs two permissions from macOS.\nAgents only ever get the apps you pick.")
                .font(.system(size: 15)).foregroundStyle(.secondary).multilineTextAlignment(.center).lineSpacing(3).padding(.top, 8)
            VStack(spacing: 14) { ForEach(Permission.allCases) { PermissionCard(model: model, permission: $0) } }.padding(.top, 30)
            Spacer(minLength: 20)
            if done {
                Button(picked == 0 ? "Choose Apps" : "Done") { model.place = picked == 0 ? .apps : .home; model.welcoming = false }.buttonStyle(PillStyle(height: 44)).keyboardShortcut(.defaultAction)
            } else {
                Button(model.hasBrowser ? "Only Use the Browser" : "Later") {
                    if model.hasBrowser { model.change(.macApps(false)) }
                    model.welcoming = false
                }
                    .buttonStyle(SegmentStyle()).frame(height: 40).padding(.horizontal, 4).glass()
            }
        }
        .padding(.horizontal, 56).padding(.top, 8).padding(.bottom, 32)
    }
}

