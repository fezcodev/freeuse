import SwiftUI

struct SettingsPage: View {
    @Bindable var model: Model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Group("While agents work") {
                    Row(symbol: "cursorarrow.motionlines", title: "Show the agent’s cursor", note: "Watch where an agent clicks in your apps.") {
                        Toggle("Show the agent’s cursor", isOn: Binding(get: { model.cursor }, set: { model.change(.cursor($0)) })).disabled(!model.hasMacApps)
                    }
                    Row(symbol: "display.2", title: "Agent Display", badge: "Experimental", note: "Agents can move windows to an extra screen that you don’t see.", last: true) {
                        Toggle("Agent Display", isOn: Binding(get: { model.agentDisplay }, set: { model.change(.agentDisplay($0)) })).disabled(!model.hasMacApps)
                    }
                }
                if model.hasMacApps { Group("Permissions from macOS") {
                    ForEach(Permission.allCases) { p in
                        Row(symbol: p.symbol, title: p.title, note: p.why, last: p == .screenshots) {
                            if model.granted.contains(p) { Chip(text: "Allowed", symbol: "checkmark") }
                            else if model.missing.contains(p) { Button("Allow") { model.allow(p) }.buttonStyle(PillStyle(width: 76, height: 30)).accessibilityLabel("Allow \(p.title)") }
                            else { Text("No answer yet").font(.system(size: 13)).foregroundStyle(.secondary) }
                        }
                    }
                } }
                Group("FreeUse") {
                    Row(symbol: "menubar.rectangle", title: "Show in the menu bar", note: "Also after a restart. Without it, open FreeUse again to get back here.") {
                        Toggle("Show in the menu bar", isOn: $model.menuBarIcon)
                    }
                    Row(symbol: model.serverUp ? "bolt.horizontal.fill" : "bolt.horizontal", title: "Server", note: server, last: true) {
                        if model.status?.log != nil { Button("Show Log") { model.showLog() }.controlSize(.large) }
                    }
                }
            }
            .toggleStyle(.switch).labelsHidden()
            .padding(.horizontal, 40).padding(.top, 14).padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var server: String {
        switch model.server?.state {
        case .running: "Running" + (model.server?.version.map { ", version \($0)" } ?? "") + (model.server?.connected == nil ? "." : ". \(model.activity).")
        case .local: "None. \(model.activity)."
        case .noAddress: "Its network address isn’t there. Agents can’t connect."
        default: "Stopped. Agents can’t connect."
        }
    }

    struct Group<Content: View>: View {
        let title: String
        let content: Content
        init(_ title: String, @ViewBuilder content: () -> Content) { self.title = title; self.content = content() }
        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.system(size: 14, weight: .bold)).padding(.leading, 6).accessibilityAddTraits(.isHeader)
                VStack(spacing: 0) { content }.card(20)
            }
        }
    }

    struct Row<Control: View>: View {
        let symbol: String, title: String
        var badge: String?
        let note: String
        var last = false
        @ViewBuilder let control: Control
        var body: some View {
            HStack(spacing: 14) {
                Disc(symbol: symbol, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(title).font(.system(size: 14, weight: .semibold))
                        if let badge {
                            Text(badge).font(.system(size: 11, weight: .semibold)).foregroundStyle(Brand.warn).padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Brand.warn.opacity(0.13), in: .capsule)
                        }
                    }
                    Text(note).font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                control
            }
            .padding(.horizontal, 16).frame(height: 62)
            .overlay(alignment: .bottom) { if !last { Rectangle().fill(Brand.edge).frame(height: 1).padding(.leading, 66) } }
        }
    }
}
