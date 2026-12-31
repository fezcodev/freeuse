import SwiftUI

struct AppsPage: View {
    @Bindable var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Allowed apps").font(.system(size: 28, weight: .bold)).accessibilityAddTraits(.isHeader)
            Text(model.apps.isEmpty ? "Agents can’t use any app on this Mac yet." : "Agents can use these \(model.apps.count) apps, and nothing else on this Mac.")
                .font(.system(size: 15)).foregroundStyle(.secondary).padding(.top, 5)
            if model.apps.isEmpty { empty } else { grid }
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
            Text("Take it from the Dock or the Finder, or choose it from a list.").font(.system(size: 14)).foregroundStyle(.secondary).padding(.top, 5)
            Button("Add App…") { model.picking = true }.buttonStyle(PillStyle()).padding(.top, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay { Dashes(radius: 26) }
        .padding(.top, 24).padding(.bottom, 20)
    }

    private func drop(_ app: AppItem) -> some View {
        VStack(spacing: 6) {
            Image(nsImage: app.icon).resizable().frame(width: 96, height: 96).shadow(color: .black.opacity(0.25), radius: 14, y: 8)
            Text("Drop to allow \(app.name)").font(.system(size: 22, weight: .bold)).padding(.top, 8)
            Text("macOS then asks for your fingerprint or password.").font(.system(size: 14)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { ZStack { Brand.base; Color.accentColor.opacity(0.09) }.clipShape(.rect(cornerRadius: 26, style: .continuous)) }
        .overlay { Dashes(radius: 26, color: .accentColor) }
        .padding(16).padding(.top, -4)
        .transition(.opacity)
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
                Button { model.remove(app) } label: {
                    Image(systemName: "minus").font(.system(size: 12, weight: .heavy)).foregroundStyle(.white)
                        .frame(width: 24, height: 24).background(Color.red.gradient, in: .circle)
                }
                .buttonStyle(.plain).padding(7).transition(.scale.combined(with: .opacity)).help("Remove \(app.name)")
            }
        }
        .contentShape(.rect)
        .onHover { over in withAnimation(.snappy(duration: 0.15)) { model.hovered = over ? app.id : nil } }
        .focusable().focused($focused)
        .onDeleteCommand { model.remove(app) }
        .contextMenu { Button("Remove \(app.name)", role: .destructive) { model.remove(app) } }
        .help(app.id)
        .accessibilityElement(children: .ignore).accessibilityLabel(app.name)
        .accessibilityAction(named: "Remove") { model.remove(app) }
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
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search your apps", text: $model.search).textFieldStyle(.plain).font(.system(size: 16))
            }
            .padding(.horizontal, 18).frame(height: 52)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    group("Open now", model.openApps)
                    group("Other apps", model.otherApps)
                    group("Always off limits", model.blockedApps, locked: true)
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
            }
            Divider()
            HStack {
                Button("Choose in Finder…") {}
                Spacer()
                Button("Done") { model.picking = false }.keyboardShortcut(.cancelAction)
            }
            .controlSize(.large).padding(14)
        }
        .scrollIndicators(.never)
        .frame(width: 440, height: 500)
        .background(Brand.base)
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
                    else if model.apps.contains(app) { Chip(text: "Allowed", symbol: "checkmark") }
                    else { Button("Allow") { model.add(app) }.buttonStyle(PillStyle(width: 64, height: 26)) }
                }
                .padding(.horizontal, 8).frame(height: 44)
            }
        }
    }
}
