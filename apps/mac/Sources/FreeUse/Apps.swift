import SwiftUI
import UniformTypeIdentifiers

struct AppsPage: View {
    @Bindable var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Allowed apps").font(.system(size: 28, weight: .bold)).accessibilityAddTraits(.isHeader)
            Text(!model.hasMacApps ? "Mac apps aren’t set up on this Mac. Run freeuse setup with --allow." : model.apps.isEmpty ? "Agents can’t use any app on this Mac yet." : !model.macAppsOn ? "Mac apps are off. Agents can use these once you turn them on." : model.apps.count == 1 ? "Agents can use this app, and nothing else on this Mac." : "Agents can use these \(model.apps.count) apps, and nothing else on this Mac.")
                .font(.system(size: 15)).foregroundStyle(.secondary).padding(.top, 5)
            if !model.hasMacApps { Spacer() } else if model.apps.isEmpty { empty } else { grid }
            HStack(spacing: 7) {
                Image(systemName: "lock.fill")
                Text("Terminal, Mail, Messages, System Settings and password apps can never be added.")
            }
            .font(.system(size: 12)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 40).padding(.top, 14).padding(.bottom, 18)
        .overlay { if let app = model.dropping { drop(app) } }
        .sheet(isPresented: $model.picking) { AppPicker(model: model) }
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 5), spacing: 14) {
                ForEach(model.apps) { app in Tile(app: app, model: model) }
                AddTile { model.picking = true }
            }
            .padding(.vertical, 22).padding(.horizontal, 2)
        }
        .scrollBounceBehavior(.basedOnSize)
        .padding(.horizontal, -2)
    }

    private var empty: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                ForEach(["calendar", "note.text", "map"], id: \.self) { symbol in
                    Image(systemName: symbol).font(.system(size: 24, weight: .medium)).foregroundStyle(.tertiary)
                        .frame(width: 60, height: 60)
                        .overlay { Dashes(radius: 15, color: .secondary.opacity(0.35)) }
                        .offset(y: symbol == "note.text" ? -10 : 0)
                }
            }
            Text("Drop an app here").font(.system(size: 20, weight: .bold)).padding(.top, 20)
            Text("Take it from the Finder, or choose it from a list.").font(.system(size: 14)).foregroundStyle(.secondary).padding(.top, 5)
            Button("Add App…") { model.picking = true }.buttonStyle(PillStyle()).padding(.top, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay { Dashes(radius: 26) }
        .padding(.top, 24).padding(.bottom, 20)
    }

    private func drop(_ app: AppItem) -> some View {
        let blocked = model.isBlocked(app.id), known = model.isAllowed(app.id)
        return VStack(spacing: 6) {
            Image(nsImage: app.icon).resizable().frame(width: 96, height: 96).shadow(color: .black.opacity(0.25), radius: 14, y: 8)
            Text(blocked ? "Agents can never use \(app.name)" : known ? "\(app.name) is already allowed" : "Drop to allow \(app.name)").font(.system(size: 22, weight: .bold)).padding(.top, 8)
            Text(blocked ? "It could give them your passwords, your messages or this Mac itself." : known ? " " : "You confirm it with Touch ID or your password.").font(.system(size: 14)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { ZStack { Brand.base; Color.accentColor.opacity(0.09) }.clipShape(.rect(cornerRadius: 26, style: .continuous)) }
        .overlay { Dashes(radius: 26, color: blocked ? .secondary : .accentColor) }
        .padding(16).padding(.top, -4)
        .transition(.opacity).allowsHitTesting(false)
    }
}

struct Tile: View {
    let app: AppItem
    let model: Model
    @FocusState private var focused: Bool

    var body: some View {
        let shown = model.hovered == app.id || focused
        VStack(spacing: 8) {
            Image(nsImage: app.icon).resizable().frame(width: 68, height: 68)
            Text(app.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
        }
        .frame(maxWidth: .infinity).frame(height: 126)
        .background { RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.primary.opacity(shown ? 0.07 : 0)) }
        .overlay(alignment: .topTrailing) {
            if shown {
                Button { model.change(.remove(id: app.id)) } label: {
                    Image(systemName: "minus").font(.system(size: 12, weight: .heavy)).foregroundStyle(.white)
                        .frame(width: 24, height: 24).background(Color.red.gradient, in: .circle)
                }
                .buttonStyle(.plain).padding(7).transition(.scale.combined(with: .opacity)).help("Remove \(app.name)").accessibilityHidden(true)
            }
        }
        .contentShape(.rect)
        .onHover { over in withAnimation(.snappy(duration: 0.15)) { model.hovered = over ? app.id : nil } }
        .focusable().focused($focused)
        .onDeleteCommand { model.change(.remove(id: app.id)) }
        .contextMenu { Button("Remove \(app.name)", role: .destructive) { model.change(.remove(id: app.id)) } }
        .help(app.id)
        .accessibilityElement(children: .ignore).accessibilityLabel(app.name).accessibilityAddTraits(.isImage)
        .accessibilityAction(named: "Remove") { model.change(.remove(id: app.id)) }
    }
}

struct AddTile: View {
    let action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: "plus").font(.system(size: 22, weight: .semibold)).foregroundStyle(Color.accentColor)
                    .frame(width: 56, height: 56)
                    .background { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.accentColor.opacity(over ? 0.14 : 0.05)) }
                    .overlay { Dashes(radius: 14, color: .accentColor.opacity(0.6)) }
                    .padding(6)
                Text("Add App").font(.system(size: 13, weight: .medium))
            }
            .frame(maxWidth: .infinity).frame(height: 126).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { over = $0 }
    }
}

struct AppPicker: View {
    @Bindable var model: Model
    @State private var open: [AppItem] = []
    @State private var others: [AppItem] = []
    @State private var blocked: [AppItem] = []
    @FocusState private var searching: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search your apps", text: $model.search).textFieldStyle(.plain).font(.system(size: 16)).focused($searching)
            }
            .padding(.horizontal, 18).frame(height: 52)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    group("Open now", open)
                    group("Other apps", others)
                    group("Always off limits", blocked, locked: true)
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
            }
            Divider()
            HStack {
                Button("Choose in Finder…") { browse() }
                Spacer()
                Button("Done") { model.picking = false }.keyboardShortcut(.cancelAction)
            }
            .controlSize(.large).padding(14)
        }
        .frame(width: 440, height: 500)
        .background(Brand.base)
        .task {
            searching = true
            let running = Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.bundleIdentifier))
            let all = await Task.detached { InstalledApps.all() }.value.map { AppItem(id: $0.id, url: $0.url) }
            blocked = all.filter { model.isBlocked($0.id) }
            let free = all.filter { !model.isBlocked($0.id) }
            open = free.filter { running.contains($0.id) }
            others = free.filter { !running.contains($0.id) }
        }
        .onDisappear { model.search = "" }
    }

    private func browse() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.prompt = "Allow"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let app = AppItem(url: url) else { model.note = "FreeUse can’t read that app."; return }
        model.allow(app)
    }

    @ViewBuilder private func group(_ title: String, _ apps: [AppItem], locked: Bool = false) -> some View {
        let hits = apps.filter { model.search.isEmpty || $0.name.localizedCaseInsensitiveContains(model.search) }
        if !hits.isEmpty {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 8).padding(.top, 8).padding(.bottom, 2)
            ForEach(hits) { app in
                HStack(spacing: 11) {
                    Image(nsImage: app.icon).resizable().frame(width: 32, height: 32).opacity(locked ? 0.5 : 1)
                    Text(app.name).font(.system(size: 14, weight: .medium)).foregroundStyle(locked ? .secondary : .primary)
                    Spacer()
                    if locked { Image(systemName: "lock.fill").font(.system(size: 12)).foregroundStyle(.tertiary).padding(.trailing, 6) }
                    else if model.isAllowed(app.id) { Chip(text: "Allowed", symbol: "checkmark") }
                    else { Button("Allow") { model.allow(app) }.buttonStyle(PillStyle(width: 64, height: 26)).accessibilityLabel("Allow \(app.name)") }
                }
                .padding(.horizontal, 8).frame(height: 44)
            }
        }
    }
}

nonisolated enum InstalledApps {
    static func all(in roots: [String] = ["/Applications", "/System/Applications", NSHomeDirectory() + "/Applications"]) -> [(id: String, url: URL)] {
        var found: [String: URL] = [:]
        func look(_ folder: URL, _ depth: Int) {
            let inside = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
            for url in inside {
                if url.pathExtension == "app" {
                    if let id = Bundle(url: url)?.bundleIdentifier, found[id] == nil { found[id] = url }
                } else if depth > 0, (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { look(url, depth - 1) }
            }
        }
        for root in roots { look(URL(fileURLWithPath: root), 2) }
        return found.map { ($0.key, $0.value) }.sorted { AppItem.name($0.url).localizedStandardCompare(AppItem.name($1.url)) == .orderedAscending }
    }
}

/// Takes an app from the Finder anywhere on the window.
struct AppDrop: DropDelegate {
    let model: Model

    private var app: AppItem? {
        guard model.hasMacApps, !model.welcoming else { return nil }
        let urls = NSPasteboard(name: .drag).readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.count == 1 ? AppItem(url: urls[0]) : nil
    }

    func validateDrop(info: DropInfo) -> Bool { app != nil }

    func dropEntered(info: DropInfo) {
        guard let app else { return }
        withAnimation(.snappy) { model.place = .apps; model.dropping = app }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        guard let app = model.dropping else { return DropProposal(operation: .forbidden) }
        return DropProposal(operation: model.isBlocked(app.id) || model.isAllowed(app.id) ? .forbidden : .copy)
    }

    func dropExited(info: DropInfo) { withAnimation(.snappy) { model.dropping = nil } }

    func performDrop(info: DropInfo) -> Bool {
        guard let app = model.dropping else { return false }
        withAnimation(.snappy) { model.dropping = nil }
        model.allow(app)
        return true
    }
}
