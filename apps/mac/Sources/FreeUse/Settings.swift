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
                    Row(symbol: "display.2", title: "Agent Display", badge: "Experimental", note: "Agents can move windows to an extra screen that you don’t see.") {
                        Toggle("Agent Display", isOn: Binding(get: { model.agentDisplay }, set: { model.change(.agentDisplay($0)) })).disabled(!model.hasMacApps)
                    }
                    Row(symbol: "lock.display", title: "Use apps while the Mac is locked", note: whileLocked, last: true) {
                        if model.lockedUseWaits == nil, let missing = model.lockedUse?.missing.first {
                            Button("Allow") { NSWorkspace.shared.open(Self.guardian(missing)) }.buttonStyle(PillStyle(width: 76, height: 30)).accessibilityLabel("Allow FreeUse Guardian")
                        }
                        Toggle("Use apps while the Mac is locked", isOn: Binding(get: { model.lockedUseWaits ?? model.lockedUse?.on ?? false }, set: { model.useWhileLocked($0) }))
                            .disabled(model.lockedUse == nil || model.lockedUseWaits != nil)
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

    private var whileLocked: String {
        guard model.lockedUseWaits == nil else { return "macOS asks for your password." }
        guard let state = model.lockedUse else { return "This build of FreeUse can’t. Its README says how to add it." }
        if !state.on || state.works && !state.outdated { return "Behind a cover. It locks again when someone touches the mouse or keyboard." }
        if let missing = state.missing.first { return "Turn on FreeUse Guardian under \(missing == "accessibility" ? "Accessibility" : "Input Monitoring")." }
        if state.outdated { return "FreeUse has changed. Turn this off and on again." }
        return model.missing.isEmpty ? "Doesn’t work right now. Turn this off and on again." : "Needs both permissions below."
    }

    static func guardian(_ missing: String) -> URL {
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + (missing == "accessibility" ? "Accessibility" : "ListenEvent"))!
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
