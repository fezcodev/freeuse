import SwiftUI

/// The soft light behind every page. It loses its colour while agents are paused.
struct Wash: View {
    var muted = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { g in
            let dark = scheme == .dark
            ZStack {
                Brand.base
                Ellipse().fill((muted ? Color.gray : Brand.sky).opacity(muted ? 0.16 : dark ? 0.34 : 0.24)).frame(width: g.size.width * 0.85, height: 360)
                    .blur(radius: 100).position(x: g.size.width * 0.18, y: 10)
                Ellipse().fill((muted ? Color.gray : Brand.pink).opacity(muted ? 0.12 : dark ? 0.24 : 0.34)).frame(width: g.size.width * 0.75, height: 340)
                    .blur(radius: 110).position(x: g.size.width * 0.88, y: 40)
            }
            .animation(.smooth(duration: 0.8), value: muted)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

struct CardBack: ViewModifier {
    var radius: CGFloat = 22
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content.background {
            shape.fill(Brand.card)
                .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.07), radius: 14, y: 5)
                .overlay { shape.strokeBorder(Brand.edge, lineWidth: scheme == .dark ? 1 : 0.5) }
        }
    }
}

extension View {
    func card(_ radius: CGFloat = 22) -> some View { modifier(CardBack(radius: radius)) }

    /// Liquid Glass where macOS has it, its nearest material elsewhere.
    @ViewBuilder func glass(tint: Color? = nil) -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular.tint(tint).interactive(), in: .capsule)
        } else {
            background(tint.map(AnyShapeStyle.init) ?? AnyShapeStyle(.regularMaterial), in: .capsule)
                .overlay { Capsule().strokeBorder(Brand.edge) }
        }
    }
}

struct Disc: View {
    let symbol: String
    var color: Color = .accentColor
    var size: CGFloat = 40
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(color.opacity(0.13), in: .circle)
            .overlay { Circle().strokeBorder(color.opacity(0.28), lineWidth: size > 44 ? 1.5 : 1) }
            .accessibilityHidden(true)
    }
}

/// The blue pill from the permission window.
struct PillStyle: ButtonStyle {
    var width: CGFloat? = nil
    var height: CGFloat = 40
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, width == nil ? 22 : 0)
            .frame(width: width, height: height)
            .background(Color.accentColor.gradient, in: .capsule)
            .brightness(configuration.isPressed ? -0.08 : 0)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
            .contentShape(.capsule)
    }
}

struct SegmentStyle: ButtonStyle {
    @State private var over = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 14).frame(height: 32)
            .background(Color.primary.opacity(configuration.isPressed ? 0.16 : over ? 0.09 : 0), in: .capsule)
            .contentShape(.capsule)
            .onHover { over = $0 }
    }
}

struct Chip: View {
    let text: String
    var symbol: String?
    var color: Color = Brand.good
    var body: some View {
        HStack(spacing: 5) {
            Text(text)
            if let symbol { Image(systemName: symbol).font(.system(size: 10, weight: .bold)) }
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(color)
        .padding(.horizontal, 11).frame(height: 26)
        .background(color.opacity(0.13), in: .capsule)
        .accessibilityElement(children: .combine)
    }
}

struct Dashes: View {
    var radius: CGFloat = 22
    var color: Color = .secondary.opacity(0.45)
    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [6, 6]))
    }
}

/// The app icon with the state of FreeUse around it: light runs around it while an agent works,
/// and a ring runs down while a timed pause lasts.
struct Emblem: View {
    let model: Model
    var size: CGFloat = 92
    @Environment(\.accessibilityReduceMotion) private var lessMotion
    private var still: Bool { lessMotion && !model.alwaysMove }

    var body: some View {
        ZStack {
            Image(nsImage: Brand.icon(size)).resizable().frame(width: size, height: size)
                .saturation(model.paused || !model.serverUp ? 0.12 : 1)
                .opacity(model.paused ? 0.75 : 1)
            switch model.pause {
            case .until(let end, let length):
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    ring(max(0, min(1, end.timeIntervalSince(context.date) / length)))
                }
            case .forever: ring(1)
            case .off:
                if model.working > 0 && model.serverUp && !model.needsPermission {
                    Circle().stroke(Color.primary.opacity(0.08), lineWidth: 3.5)
                    TimelineView(.animation(minimumInterval: 1 / 60, paused: still)) { context in
                        let turn = still ? 0 : context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.6) / 2.6 * 360
                        Circle().trim(from: 0, to: 0.42)
                        .stroke(AngularGradient(colors: [Brand.sky.opacity(0), Brand.sky, Brand.pink], center: .center, startAngle: .zero, endAngle: .degrees(152)), style: .init(lineWidth: 3.5, lineCap: .round))
                        .rotationEffect(.degrees(turn - 60))
                    }
                }
            }
        }
        .frame(width: size + 34, height: size + 34)
        .overlay(alignment: .bottomTrailing) {
            if model.paused { badge("pause.fill", .secondary) }
            else if model.needsPermission || !model.serverUp { badge("exclamationmark", Brand.warn) }
        }
        .accessibilityHidden(true)
    }

    private func ring(_ part: Double) -> some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.10), lineWidth: 4)
            Circle().trim(from: 0, to: part)
                .stroke(Color.primary.opacity(0.55), style: .init(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(2)
    }

    private func badge(_ symbol: String, _ color: Color) -> some View {
        Image(systemName: symbol).font(.system(size: 13, weight: .heavy)).foregroundStyle(.white)
            .frame(width: 30, height: 30)
            .background { Circle().fill(Brand.base); Circle().fill(color).padding(2.5) }
            .offset(x: -8, y: -8)
    }
}

struct IconRow: View {
    let apps: [AppItem]
    var size: CGFloat = 30
    var limit = 5
    var body: some View {
        HStack(spacing: -size * 0.16) {
            ForEach(apps.prefix(limit)) { Image(nsImage: $0.icon).resizable().frame(width: size, height: size) }
            if apps.count > limit {
                Text("+\(apps.count - limit)").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).fixedSize().padding(.leading, size * 0.3)
            }
        }
        .accessibilityHidden(true)
    }
}
