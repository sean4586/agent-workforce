import SwiftUI

@MainActor
struct HQApproverPanel: View {
    @Environment(AppState.self) private var appState
    @State private var showLog = false

    var body: some View {
        let approver = HQAutoApprover.shared
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Text("APPROVE MODES").font(HUD.mono(11, weight: .semibold)).tracking(1.2).foregroundStyle(HUD.muted)
                    Spacer()
                    HQApproverPill()
                }
                Text(headline(approver)).font(HUD.heading(14)).foregroundStyle(approver.allMode && approver.on ? HUD.dangerText : HUD.text)
                if approver.on {
                    Text("Connection: \(appState.hqLive ? "synced with backend" : "connecting…")  ·  approved this run: \(approver.approvedCount)")
                        .font(HUD.body(12)).foregroundStyle(HUD.muted)
                }
                if !approver.manual.isEmpty {
                    Text("Waiting for you: \(approver.manual.count) — answer them in the pending approvals tray below.")
                        .font(HUD.body(12)).foregroundStyle(HUD.waiting)
                }
                if !approver.hotkeyNote.isEmpty {
                    Text(approver.hotkeyNote).font(HUD.body(11)).foregroundStyle(HUD.idle)
                }
                controls(approver)
                HStack(spacing: 8) {
                    Text("Auto-off after").font(HUD.body(12)).foregroundStyle(HUD.muted)
                    Picker("", selection: Binding(
                        get: { approver.neverMode ? 0 : approver.minutes },
                        set: { value in
                            if value == 0 { approver.neverMode = true } else { approver.minutes = value; approver.neverMode = false }
                        }
                    )) {
                        ForEach(HQAutoApprover.durations, id: \.self) { Text("\($0) min").tag($0) }
                        Text("Never (until stopped)").tag(0)
                    }
                    .labelsHidden().pickerStyle(.menu).fixedSize()
                    Spacer()
                    Button("Setup Guide") { appState.openSetupGuide() }.buttonStyle(HUDButtonStyle(.quiet, height: 26))
                    Button("Show log") { approver.revealLog() }.buttonStyle(HUDButtonStyle(.quiet, height: 26))
                }
                DisclosureGroup(isExpanded: $showLog) {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            if approver.log.isEmpty {
                                Text("Nothing yet. Decisions appear here (and in ~/Library/Logs/AgentWorkforceApprover.log).")
                                    .font(HUD.body(11)).foregroundStyle(HUD.idle)
                            }
                            ForEach(approver.log.reversed()) { entry in
                                HStack(alignment: .top, spacing: 6) {
                                    Text(entry.date, format: .dateTime.hour().minute().second()).font(HUD.mono(10)).foregroundStyle(HUD.idle)
                                    Text(entry.text).font(HUD.mono(10.5)).foregroundStyle(color(entry.kind))
                                        .lineLimit(3).textSelection(.enabled)
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 160)
                } label: {
                    Text("Approval log (\(approver.log.count))").font(HUD.body(12)).foregroundStyle(HUD.muted)
                }
            }
        }
        .panel(padding: 14, glow: approver.on ? (approver.allMode ? HUD.dangerText : HUD.live) : nil)
        .task { approver.attach(appState) }
    }

    private func headline(_ approver: HQAutoApprover) -> String {
        if approver.locked { return "EMERGENCY LOCKED" }
        guard approver.on else { return "Auto-approve OFF" }
        return approver.allMode ? "APPROVE-ALL ON — literally everything" : "AUTO-APPROVE ON — read-only allowlist only"
    }

    @ViewBuilder
    private func controls(_ approver: HQAutoApprover) -> some View {
        HStack(spacing: 8) {
            if approver.locked {
                Button("Unlock (re-enable start)") { approver.unlock() }.buttonStyle(HUDButtonStyle(.secondary, height: 30))
            } else if approver.on {
                Button("Stop  ⌃⌥⌘S") { approver.stop("button") }.buttonStyle(HUDButtonStyle(.secondary, height: 30))
                if approver.neverMode {
                    Button("Switch to timed \(approver.minutes) min") { approver.neverMode = false }.buttonStyle(HUDButtonStyle(.quiet, height: 30))
                } else {
                    Button("Extend to full \(approver.minutes) min") { approver.start() }.buttonStyle(HUDButtonStyle(.quiet, height: 30))
                }
            } else {
                Button(approver.neverMode ? "Start (until stopped)  ⌃⌥⌘A" : "Start for \(approver.minutes) min  ⌃⌥⌘A") { approver.start() }
                    .buttonStyle(HUDButtonStyle(.primary, accent: HUD.live, height: 30))
            }
            if !approver.locked {
                if approver.allMode {
                    Button("Switch to safe allowlist") { approver.setMode(all: false) }.buttonStyle(HUDButtonStyle(.secondary, height: 30))
                } else {
                    Button(approver.on ? "Switch to APPROVE ALL  ⌃⌥⌘L" : "Start APPROVE ALL  ⌃⌥⌘L") { approver.startAll() }
                        .buttonStyle(HUDButtonStyle(.danger, height: 30))
                        .help("Approves every tool request, including risky ones (tagged ⚠️ in the log). Never remembered across launches.")
                }
            }
            Spacer()
            Button("EMERGENCY STOP + lock  ⌃⌥⌘Esc") { approver.emergency() }.buttonStyle(HUDButtonStyle(.danger, height: 30))
        }
    }

    private func color(_ kind: HQAutoApprover.Entry.Kind) -> Color {
        switch kind {
        case .approved: return HUD.live
        case .manual: return HUD.waiting
        case .warning: return HUD.dangerText
        case .info: return HUD.text2
        }
    }
}

struct HQApproverPill: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        let approver = HQAutoApprover.shared
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            Text(approver.statusText)
                .font(HUD.mono(11, weight: approver.on ? .bold : .regular))
                .foregroundStyle(approver.locked || (approver.on && approver.allMode) ? HUD.dangerText : (approver.on ? HUD.live : HUD.muted))
                .padding(.horizontal, 8).frame(height: 22)
                .background(Capsule().fill(Color.white.opacity(0.05)))
        }
        .task { approver.attach(appState) }
        .help("Approve modes: ⌃⌥⌘A start · ⌃⌥⌘L approve-all · ⌃⌥⌘S stop · ⌃⌥⌘Esc emergency")
    }
}
