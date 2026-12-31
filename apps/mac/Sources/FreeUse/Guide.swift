import SwiftUI

/// How a person allows FreeUse in System Settings.
enum GuideWay {
    case drag
    /// macOS 27.3 takes no dragged apps any more. "+" there offers the apps that asked.
    case pick
    /// Dragging is hard with VoiceOver: macOS lists FreeUse itself, switched off.
    case turnOn

    static var here: GuideWay {
        if #available(macOS 27.3, *) { return .pick }
        return NSWorkspace.shared.isVoiceOverEnabled ? .turnOn : .drag
    }
}

/// Floats under System Settings. The whole tile can be dragged into the list there.
struct GuidePanel: View {
    let permission: Permission
    let step: Int, steps: Int
    let way: GuideWay
    let engine: URL
    let back: () -> Void
    @State private var lift = false
    @State private var dragging = false
    @Environment(\.accessibilityReduceMotion) private var still

    private var title: String {
        switch way {
        // Below the list for screenshots is a second one, only for sound.
        case .drag: permission == .accessibility ? "Drag FreeUse into the list, or turn it on there" : "Drag FreeUse into the upper list"
        case .pick: "Add FreeUse to the list above"
        case .turnOn: "Turn on FreeUse in the list above"
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: way == .pick ? "list.number" : "arrow.up").font(.system(size: 17, weight: .bold)).foregroundStyle(Color.accentColor)
                    .offset(y: way == .pick ? 0 : lift ? -3 : 2).accessibilityHidden(true)
                    .onAppear { if !still { withAnimation(.easeInOut(duration: 0.7).repeatForever()) { lift = true } } }
                Text(title).font(.system(size: 14, weight: .semibold))
                Spacer()
                if steps > 1 { Text("\(step) of \(steps)").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).monospacedDigit() }
            }
            .padding(.horizontal, 6)
            HStack(spacing: 10) {
                Button(action: back) { Image(systemName: "chevron.left").font(.system(size: 13, weight: .bold)).frame(width: 34, height: 46).contentShape(.rect) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Back to FreeUse").help("Back to FreeUse")
                if way == .pick {
                    HStack(spacing: 8) {
                        ForEach(Array(["Press + there", "Pick FreeUse", "Confirm"].enumerated()), id: \.0) { index, text in
                            HStack(spacing: 7) {
                                Text("\(index + 1)").font(.system(size: 12, weight: .bold)).foregroundStyle(.white).frame(width: 21, height: 21).background(Color.accentColor.gradient, in: .circle)
                                Text(text).font(.system(size: 13, weight: .semibold)).lineLimit(1).fixedSize()
                            }
                            .frame(maxWidth: .infinity).frame(height: 46)
                            .background(Self.tile, in: .rect(cornerRadius: 13, style: .continuous))
                        }
                    }
                } else {
                    GuideTile()
                        .opacity(dragging ? 0.35 : 1)
                        .shadow(color: .black.opacity(0.10), radius: 5, y: 2)
                        .overlay { if way == .drag { DragSource(file: engine, dragging: $dragging) } }
                        .accessibilityElement(children: .ignore).accessibilityLabel("FreeUse")
                }
            }
        }
        .padding(EdgeInsets(top: 13, leading: 14, bottom: 14, trailing: 14))
        .frame(width: Self.width)
        .modifier(PanelGlass(radius: 24))
    }

    static let width: CGFloat = 460
    static let tile = Color(light: .white, dark: NSColor(white: 1, alpha: 0.12))
}

struct GuideTile: View {
    var body: some View {
        HStack(spacing: 11) {
            Image(nsImage: Brand.icon(34))
            Text("FreeUse").font(.system(size: 15, weight: .semibold))
            Spacer()
            Image(systemName: "hand.draw").font(.system(size: 14)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 10).frame(height: 46)
        .background(GuidePanel.tile, in: .rect(cornerRadius: 13, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Brand.edge) }
    }
}

/// System Settings takes a file from the Finder's kind of drag, which SwiftUI's own does not start reliably from a floating panel.
struct DragSource: NSViewRepresentable {
    let file: URL
    @Binding var dragging: Bool

    func makeNSView(context: Context) -> Source { Source() }
    func updateNSView(_ view: Source, context: Context) {
        view.file = file
        view.changed = { dragging = $0 }
    }

    final class Source: NSView, NSDraggingSource {
        var file: URL?
        var changed: (Bool) -> Void = { _ in }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        override func mouseDown(with event: NSEvent) {}

        override func mouseDragged(with event: NSEvent) {
            guard let file else { return }
            let item = NSDraggingItem(pasteboardWriter: file as NSURL)
            let picture = ImageRenderer(content: GuideTile().frame(width: bounds.width).environment(\.colorScheme, effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light))
            picture.scale = window?.backingScaleFactor ?? 2
            item.setDraggingFrame(bounds, contents: picture.nsImage)
            beginDraggingSession(with: [item], event: event, source: self).animatesToStartingPositionsOnCancelOrFail = true
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
        func draggingSession(_ session: NSDraggingSession, willBeginAt point: NSPoint) { changed(true) }
        func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) { changed(false) }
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

/// Opens System Settings at one permission and keeps the panel under its window until macOS says yes.
final class Guide {
    private static let settingsID = "com.apple.systempreferences"
    private let model: Model
    private let showWindow: () -> Void
    private var panel: NSPanel?
    private var timer: Timer?
    private var from: CGRect?
    private var opened = Date.distantPast
    private var step = 0
    private var current: Permission?
    private var flying = false

    init(model: Model, showWindow: @escaping () -> Void) {
        self.model = model
        self.showWindow = showWindow
    }

    func show(_ permission: Permission, from frame: CGRect?) {
        guard let engine = model.status?.engine else { model.guiding = nil; model.note = "FreeUse’s app engine isn’t built yet."; return }
        let first = panel == nil
        if first { step = 1 } else if permission != current { step += 1 }
        current = permission
        let steps = first ? max(1, model.missing.count) : max(step, 2)
        from = first ? frame : nil
        opened = .now
        let view = NSHostingView(rootView: GuidePanel(permission: permission, step: step, steps: steps, way: .here, engine: URL(fileURLWithPath: engine)) { [weak self] in
            self?.close()
            self?.showWindow()
        })
        view.frame.size = view.fittingSize
        let panel = panel ?? makePanel(view.frame)
        panel.contentView = view
        self.panel = panel
        Task {
            await model.prepare(permission, ask: GuideWay.here != .drag)
            guard model.guiding == permission else { return }
            NSWorkspace.shared.open(permission.settings)
        }
        timer?.invalidate()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.follow() } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        watch(permission)
    }

    /// The second permission follows at once. With both, the window comes back.
    private func watch(_ permission: Permission) {
        withObservationTracking { _ = (model.granted, model.guiding) } onChange: { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self, self.panel != nil, self.model.guiding == permission else { return }
                guard self.model.granted.contains(permission) else { return self.watch(permission) }
                if let next = self.model.missing.first { self.model.allow(next) }
                else { self.close(); self.showWindow() }
            } }
        }
    }

    func close() {
        timer?.invalidate()
        timer = nil
        panel?.orderOut(nil)
        panel = nil
        withAnimation { model.guiding = nil }
    }

    private func makePanel(_ frame: NSRect) -> NSPanel {
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .fullScreenAuxiliary]
        return panel
    }

    private func follow() {
        guard let panel else { return }
        // Nobody is at it any more, and each check starts the engine.
        if Date.now.timeIntervalSince(opened) > 600 { return close() }
        guard let settings = NSRunningApplication.runningApplications(withBundleIdentifier: Self.settingsID).first else {
            // Somebody quit System Settings.
            if Date.now.timeIntervalSince(opened) > 8 { close() }
            return
        }
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.settingsID, let window = Self.window(of: settings.processIdentifier) else {
            return panel.orderOut(nil)
        }
        let target = Self.place(panel.frame.size, under: window, on: NSScreen.screens.map(\.visibleFrame))
        if panel.isVisible { if panel.frame.origin != target && !flying { panel.setFrameOrigin(target) }; return }
        guard let from, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            panel.setFrameOrigin(target)
            return panel.orderFrontRegardless()
        }
        // It flies out of the button that was pressed.
        self.from = nil
        flying = true
        panel.alphaValue = 0
        panel.setFrameOrigin(NSPoint(x: from.midX - panel.frame.width / 2, y: from.midY - panel.frame.height / 2))
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.55
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            panel.animator().setFrame(NSRect(origin: target, size: panel.frame.size), display: true)
            panel.animator().alphaValue = 1
        } completionHandler: { MainActor.assumeIsolated { self.flying = false } }
    }

    static func window(of pid: pid_t) -> CGRect? {
        guard let top = NSScreen.screens.first?.frame.maxY, let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]] else { return nil }
        let frames = list.compactMap { info -> CGRect? in
            guard info[kCGWindowOwnerPID as String] as? pid_t == pid, info[kCGWindowLayer as String] as? Int == 0,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return CGRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height)
        }
        return frames.max { $0.width * $0.height < $1.width * $1.height }
    }

    /// Below the window, centred on its content beside the sidebar, and never off the screen.
    nonisolated static func place(_ size: CGSize, under window: CGRect, on screens: [CGRect]) -> CGPoint {
        func shared(_ screen: CGRect) -> CGFloat { let both = screen.intersection(window); return both.isNull ? 0 : both.width * both.height }
        let screen = screens.max { shared($0) < shared($1) } ?? window
        let sidebar = min(max(window.width * 0.29, 214), 272)
        let x = window.minX + sidebar + (window.width - sidebar - size.width) / 2
        return CGPoint(x: min(max(x, screen.minX + 12), screen.maxX - size.width - 12), y: max(window.minY - size.height + 8, screen.minY + 12))
    }
}
