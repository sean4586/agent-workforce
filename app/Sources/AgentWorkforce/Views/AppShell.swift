import SwiftUI

@MainActor
public struct AppShell: View {
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var confirmHalt = false

    public init() {}

    public var body: some View {
        @Bindable var state = appState
        let accent = appState.accent.color
        let motion = !(systemReduceMotion || appState.reduceMotion)

        VStack(spacing: 0) {
            TopBar(confirmHalt: $confirmHalt)

            if let banner = appState.statusBanner {
                HStack(spacing: 10) {
                    Image(systemName: "info.circle.fill").foregroundStyle(accent)
                    Text(banner).font(HUD.body(12)).foregroundStyle(HUD.text)
                    Spacer()
                    Button("Dismiss") { appState.statusBanner = nil }
                        .buttonStyle(HUDButtonStyle(.quiet, height: 22))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(HUD.card.opacity(0.9))
                .overlay(Rectangle().frame(height: 1).foregroundStyle(HUD.hairline), alignment: .bottom)
            }

            Group {
                switch appState.currentNav {
                case .agents: AgentsView()
                case .setup: SetupGuideView()
                case .settings: SettingsView()
                }
            }
            .id(appState.currentNav)
            .transition(motion ? .blurFade : .opacity)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            ApprovalsTray()
        }
        .background(
            ZStack {
                HUD.background
                NeuralField(
                    accent: appState.accent.nsColor,
                    activity: appState.activityLevel,
                    motion: motion,
                    event: appState.brainEvent,
                    agentStates: appState.agentStateMap,
                    ripple: appState.fieldRipple
                )
            }
            .ignoresSafeArea()
        )
        .foregroundStyle(HUD.text)
        .preferredColorScheme(.dark)
        .tint(accent)
        .environment(\.accentColor, accent)
        .environment(\.motionEnabled, motion)
        .sheet(isPresented: $state.showAssignSheet) {
            AssignWorkSheet()
                .environment(appState)
        }
        .sheet(isPresented: $state.showHireSheet) {
            HireAgentSheet()
                .environment(appState)
        }
        .confirmationDialog("Stop Coordinator and all workers?", isPresented: $confirmHalt) {
            Button("Stop everything", role: .destructive) {
                Task { await appState.emergencyHalt() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This aborts all running agent tasks and denies pending tool approvals.")
        }
        .alert(
            "Action failed",
            isPresented: Binding(get: { appState.haltError != nil }, set: { if !$0 { appState.haltError = nil } })
        ) {
            Button("OK") { appState.haltError = nil }
        } message: {
            Text(appState.haltError ?? "")
        }
    }
}

@MainActor
private struct TopBar: View {
    @Environment(AppState.self) private var appState
    @Binding var confirmHalt: Bool

    var body: some View {
        let accent = appState.accent.color
        HStack(spacing: 14) {
            // Space for macOS traffic lights
            Spacer().frame(width: 64)

            HStack(spacing: 8) {
                Circle()
                    .fill(accent)
                    .frame(width: 8, height: 8)
                    .shadow(color: accent.opacity(0.7), radius: 6)
                Text("AGENT WORKFORCE")
                    .font(HUD.mono(11, weight: .semibold))
                    .tracking(1.6)
                    .foregroundStyle(HUD.text)
            }

            HStack(spacing: 4) {
                ForEach(NavigationTab.allCases) { tab in
                    let active = appState.currentNav == tab
                    Button {
                        appState.currentNav = tab
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: tab.icon).font(.system(size: 11, weight: .medium))
                            Text(tab.rawValue).font(HUD.body(12, weight: active ? .semibold : .medium))
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .background(
                            Capsule().fill(active ? accent.opacity(0.18) : Color.clear)
                        )
                        .overlay(
                            Capsule().strokeBorder(active ? accent.opacity(0.45) : Color.clear, lineWidth: 1)
                        )
                        .foregroundStyle(active ? HUD.text : HUD.muted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(Capsule().fill(Color.white.opacity(0.04)))
            .overlay(Capsule().strokeBorder(HUD.hairline, lineWidth: 1))

            Spacer()

            HStack(spacing: 6) {
                LiveDot(appState.hqReachable ? (appState.hqLive ? .live : .waiting) : .error, size: 6, pulse: false)
                Text(appState.hqReachable ? (appState.hqLive ? "Backend Live" : "Connecting…") : "Offline")
                    .font(HUD.mono(11))
                    .foregroundStyle(appState.hqReachable ? HUD.text2 : HUD.dangerText)
            }
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(Capsule().fill(Color.white.opacity(0.04)))
            .overlay(Capsule().strokeBorder(HUD.hairline, lineWidth: 1))
            .onTapGesture { appState.currentNav = .setup }

            HQApproverPill()

            Button("Stop All") { confirmHalt = true }
                .buttonStyle(HUDButtonStyle(.danger, height: 26))
                .disabled(!appState.hqReachable)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(HUD.background.opacity(0.65))
        .overlay(Rectangle().frame(height: 1).foregroundStyle(HUD.hairline), alignment: .bottom)
    }
}
