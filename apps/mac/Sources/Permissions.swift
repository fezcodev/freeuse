import SwiftUI

struct PermissionCard: View {
    let model: Model
    let permission: Permission
    var compact = false
    @State private var frame = CGRect.zero

    var body: some View {
        if model.guiding == permission {
            Text("Finish in System Settings").font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity).frame(height: compact ? 74 : 100)
                .overlay { Dashes() }
                .transition(.opacity)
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
                    Button("Allow") { model.allow(permission, frame) }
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
    @Bindable var model: Model
    var body: some View {
        let done = model.missing.isEmpty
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
            Text(done ? "Now pick the apps that agents may use.\nYou can change this at any time." : "Give FreeUse two permissions, and then pick the apps.\nAgents only ever get the apps you pick.")
                .font(.system(size: 15)).foregroundStyle(.secondary).multilineTextAlignment(.center).lineSpacing(3).padding(.top, 8)
            VStack(spacing: 14) { ForEach(Permission.allCases) { PermissionCard(model: model, permission: $0) } }.padding(.top, 30)
            Spacer(minLength: 20)
            if done {
                Button("Choose Apps") { model.firstStart = false; model.place = .apps }.buttonStyle(PillStyle(height: 44))
            } else {
                Button("Only Use the Browser") { model.appsOn = false; model.firstStart = false }
                    .buttonStyle(SegmentStyle()).frame(height: 40).padding(.horizontal, 4).glass()
            }
        }
        .padding(.horizontal, 56).padding(.top, 8).padding(.bottom, 32)
    }
}

/// Floats under the list in System Settings. The whole tile can be dragged into that list.
struct GuidePanel: View {
    let permission: Permission
    var step = 1
    /// macOS 27.3 no longer takes a dragged app in these lists: then the panel names the steps instead.
    var steps = false
    @State private var lift = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: steps ? "list.number" : "arrow.up").font(.system(size: 17, weight: .bold)).foregroundStyle(Color.accentColor)
                    .offset(y: steps ? 0 : lift ? -3 : 2)
                    .onAppear { if !still { withAnimation(.easeInOut(duration: 0.7).repeatForever()) { lift = true } } }
                Text(steps ? "Add FreeUse to the list above" : "Drag FreeUse into the list above").font(.system(size: 14, weight: .semibold))
                Spacer()
                Text("\(step) of 2").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).monospacedDigit()
            }
            .padding(.horizontal, 6)
            if steps {
                HStack(spacing: 8) {
                    ForEach(Array(["Press + there", "Pick FreeUse", "Confirm"].enumerated()), id: \.0) { index, text in
                        HStack(spacing: 7) {
                            Text("\(index + 1)").font(.system(size: 12, weight: .bold)).foregroundStyle(.white).frame(width: 21, height: 21).background(Color.accentColor.gradient, in: .circle)
                            Text(text).font(.system(size: 13, weight: .semibold)).lineLimit(1).fixedSize()
                        }
                        .frame(maxWidth: .infinity).frame(height: 46)
                        .background(Color(light: .white, dark: NSColor(white: 1, alpha: 0.12)), in: .rect(cornerRadius: 13, style: .continuous))
                    }
                }
            } else { HStack(spacing: 10) {
                Button {} label: { Image(systemName: "chevron.left").font(.system(size: 13, weight: .bold)).frame(width: 34, height: 46).contentShape(.rect) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Back to FreeUse")
                HStack(spacing: 11) {
                    Image(nsImage: Brand.icon(34))
                    Text("FreeUse").font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Image(systemName: "hand.draw").font(.system(size: 14)).foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 10).frame(height: 46)
                .background(Color(light: .white, dark: NSColor(white: 1, alpha: 0.12)), in: .rect(cornerRadius: 13, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Brand.edge) }
                .shadow(color: .black.opacity(0.10), radius: 5, y: 2)
            } }
        }
        .padding(EdgeInsets(top: 13, leading: 14, bottom: 14, trailing: 14))
        .frame(width: 440)
        .modifier(PanelGlass(radius: 24))
    }
}

struct PanelGlass: ViewModifier {
    let radius: CGFloat
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(macOS 26, *) { content.glassEffect(.regular, in: shape) }
        else { content.background(.regularMaterial, in: shape).overlay { shape.strokeBorder(Brand.edge) } }
    }
}
