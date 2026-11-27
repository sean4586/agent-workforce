import SwiftUI

@MainActor
struct AgentsView: View {
    @Environment(AppState.self) private var appState
    @State private var filter: Filter = .all
    @State private var selected: String? = nil
    @State private var stopping: Set<String> = []

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", working = "Working", waiting = "Waiting", idle = "Idle"
        var id: String { rawValue }
    }

    var body: some View {
        let accent = appState.accent.color
        let onDuty = appState.agents.filter { $0.isBusy || $0.isWaiting }
        VStack(alignment: .leading, spacing: 18) {
            ScreenHeader(eyebrow: "Workspace / Team", title: "Workforce", subtitle: subtitle) {
                if !appState.hqReachable {
                    Button("Setup Guide") { appState.openSetupGuide() }
                        .buttonStyle(HUDButtonStyle(.secondary, accent: accent))
                } else {
                    Button("Run Demo") { Task { await appState.runDemo() } }
                        .buttonStyle(HUDButtonStyle(.quiet, accent: accent))
                    Button("Hire Agent") { appState.showHireSheet = true }
                        .buttonStyle(HUDButtonStyle(.secondary, accent: accent))
                }
                Button("Assign work") { appState.openAssignWork() }
                    .buttonStyle(HUDButtonStyle(.primary, accent: accent))
                    .disabled(!appState.hqReachable)
            }
            .reveal(0)

            dutyStrip(onDuty, accent: accent).reveal(0.06)

            HQApproverPanel().reveal(0.09)

            HStack(alignment: .top, spacing: 16) {
                roster(accent: accent).reveal(0.12)
                ActivityPanel(selected: $selected)
                    .frame(width: 300)
                    .frame(maxHeight: .infinity)
                    .reveal(0.18)
            }
        }
        .padding(.horizontal, 32)
        .padding(.top, 10)
        .padding(.bottom, 26)
    }

    private var subtitle: String {
        guard appState.hqReachable else {
            return "Local backend is offline (\(appState.backendURLString)). Open Setup Guide to start it."
        }
        return "\(appState.agents.count) agents · tool calls and utilisation measured locally · statuses live over WebSocket"
    }

    // MARK: On duty

    @ViewBuilder
    private func dutyStrip(_ onDuty: [HQAgent], accent: Color) -> some View {
        if onDuty.isEmpty {
            HStack(spacing: 16) {
                ZStack {
                    Circle().stroke(accent.opacity(0.25), lineWidth: 1).frame(width: 30, height: 30)
                    Circle().stroke(accent.opacity(0.12), lineWidth: 1).frame(width: 40, height: 40)
                    Image(systemName: "moon.zzz").font(.system(size: 17)).foregroundStyle(accent)
                }
                .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text(appState.hqReachable ? "Nobody's on duty" : "Backend offline").font(HUD.heading(17))
                    Text(appState.hqReachable
                         ? "\(appState.agents.count) agents idle and ready. Working agents appear here with their latest activity."
                         : "Start the local server (`cd server && npm start`) or follow the built-in Setup Guide.")
                        .font(HUD.body(13)).foregroundStyle(HUD.muted)
                }
                Spacer()
                if !appState.hqReachable {
                    Button("Open Setup Guide") { appState.openSetupGuide() }
                        .buttonStyle(HUDButtonStyle(.primary, accent: accent, height: 30))
                }
            }
            .panel(padding: 16)
        } else {
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    ForEach(onDuty) { agent in dutyCard(agent, accent: accent) }
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 2)
            }
            .scrollIndicators(.never)
            .frame(minHeight: 150, maxHeight: 195)
        }
    }

    private func dutyCard(_ agent: HQAgent, accent: Color) -> some View {
        let state = agent.liveState
        if agent.isWaiting, let approval = appState.pendingApproval(for: agent.name) {
            return AnyView(
                ApprovalCard(approval: approval, inline: true)
                    .frame(width: 320)
                    .onTapGesture { selected = agent.displayName }
            )
        }
        return AnyView(
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    AgentAvatar(agent.displayName, state: state, size: 38)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(agent.displayName).font(HUD.heading(14)).lineLimit(1)
                        Text(agent.model).font(HUD.mono(11)).foregroundStyle(HUD.text2).lineLimit(1)
                    }
                    Spacer()
                    StatusChip(agent.status, state: state)
                }
                Text(appState.activityFeed.first { $0.agent == agent.displayName }?.line ?? "No activity reported yet")
                    .font(HUD.body(12)).foregroundStyle(HUD.text2).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 0)
                HStack {
                    Text("\(agent.toolCalls.map { $0.formatted() } ?? "—") tool calls").font(HUD.mono(11)).foregroundStyle(HUD.muted)
                    Spacer()
                    stopButton(agent)
                }
            }
            .frame(width: 290, height: 128)
            .panel(padding: 14, glow: state.color, emphasis: true)
            .onTapGesture { selected = agent.displayName }
        )
    }

    // MARK: Roster

    private func roster(accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                SectionHeading("Roster")
                Spacer()
                ForEach(Filter.allCases) { f in
                    Button("\(f.rawValue) \(count(f))") { filter = f }
                        .buttonStyle(HUDButtonStyle(filter == f ? .secondary : .quiet, accent: accent, height: 28))
                }
            }
            let latest = latestByAgent
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(groups, id: \.title) { group in
                        HStack(spacing: 8) {
                            Capsule().fill(group.color).frame(width: 14, height: 2)
                            Text("\(group.title) · \(group.agents.count)").font(.system(size: 11, weight: .semibold)).tracking(1)
                                .foregroundStyle(group.color == HUD.idle ? HUD.muted : group.color)
                        }
                        .padding(.top, 10).padding(.bottom, 4).padding(.horizontal, 8)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 12)], spacing: 12) {
                            ForEach(group.agents) { agent in rosterRow(agent, latest: latest[agent.displayName], accent: accent) }
                        }
                    }
                    if appState.agents.isEmpty {
                        Text(appState.hqReachable ? "No agents in roster yet. Click Hire Agent to add one." : "Start the local server to load your agents.")
                            .font(HUD.body(13)).foregroundStyle(HUD.muted).padding(8)
                    }
                }
                .padding(.bottom, 18)
            }
            .scrollIndicators(.automatic)
            .scrollFade()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .panel(padding: 18)
    }

    private var latestByAgent: [String: ActivityItem] {
        var result: [String: ActivityItem] = [:]
        for item in appState.activityFeed where result[item.agent] == nil { result[item.agent] = item }
        return result
    }

    private func rosterRow(_ agent: HQAgent, latest: ActivityItem?, accent: Color) -> some View {
        let isSelected = selected == agent.displayName
        let pendingApproval = appState.pendingApproval(for: agent.name)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                AgentAvatar(agent.displayName, state: agent.liveState, size: 36)
                VStack(alignment: .leading, spacing: 3) {
                    Text(agent.displayName).font(HUD.heading(14)).lineLimit(1)
                    Text(agent.role).font(HUD.body(11)).foregroundStyle(HUD.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                StatusDot(agent.liveState.color, glow: false, size: 6)
            }
            Text(agent.model).font(HUD.mono(11)).foregroundStyle(accent).lineLimit(1)

            if agent.isWaiting, let approval = pendingApproval {
                ApprovalCard(approval: approval, inline: true, bordered: false)
            } else {
                Text(latest?.line ?? "No activity reported")
                    .font(HUD.body(12)).foregroundStyle(HUD.text2).lineLimit(2)
                    .frame(height: 34, alignment: .topLeading)
            }
            HStack {
                Text("\(agent.toolCalls.map { $0.formatted() } ?? "—") calls")
                    .font(HUD.mono(11)).foregroundStyle(HUD.muted)
                Spacer()
                if let latest {
                    Text(relativeTime(latest.date)).font(HUD.body(11)).foregroundStyle(HUD.muted)
                }
                if !agent.canStop {
                    Button("Assign") { appState.openAssignWork(for: agent.name) }
                        .buttonStyle(HUDButtonStyle(.quiet, accent: accent, height: 24))
                }
                stopButton(agent)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 16).fill(isSelected ? accent.opacity(0.12) : HUD.raised.opacity(0.65)))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(isSelected ? accent.opacity(0.6) : (agent.isWaiting ? HUD.waiting.opacity(0.4) : HUD.hairline)))
        .eventFlash(appState.statusChangedAt[agent.name], color: agent.liveState.color)
        .contentShape(Rectangle())
        .onTapGesture { selected = isSelected ? nil : agent.displayName }
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { selected = isSelected ? nil : agent.displayName }
    }

    @ViewBuilder
    private func stopButton(_ agent: HQAgent) -> some View {
        if agent.canStop || stopping.contains(agent.name) {
            Button(stopping.contains(agent.name) ? "Sent" : "Stop") {
                stopping.insert(agent.name)
                Task {
                    await appState.stopAgent(agent.name)
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    stopping.remove(agent.name)
                }
            }
            .buttonStyle(HUDButtonStyle(.danger, height: 26))
            .disabled(stopping.contains(agent.name))
            .help(agent.name == "boss" ? "Stops Coordinator and every worker" : "Stop \(agent.name)")
            .transition(.opacity)
        }
    }

    private struct Group { let title: String; let color: Color; let agents: [HQAgent] }

    private var groups: [Group] {
        let list = appState.agents.filter {
            switch filter {
            case .all: return true
            case .working: return $0.isBusy
            case .waiting: return $0.isWaiting
            case .idle: return !$0.isBusy && !$0.isWaiting
            }
        }
        let byCalls: (HQAgent, HQAgent) -> Bool = { ($0.toolCalls ?? -1) > ($1.toolCalls ?? -1) }
        return [
            Group(title: "WORKING", color: HUD.live, agents: list.filter(\.isBusy).sorted(by: byCalls)),
            Group(title: "WAITING ON APPROVAL", color: HUD.waiting, agents: list.filter(\.isWaiting).sorted(by: byCalls)),
            Group(title: "IDLE", color: HUD.idle, agents: list.filter { $0.liveState == .idle }.sorted(by: byCalls)),
            Group(title: "STATUS UNKNOWN", color: HUD.danger, agents: list.filter { $0.liveState == .unknown }.sorted(by: byCalls))
        ].filter { !$0.agents.isEmpty }
    }

    private func count(_ f: Filter) -> Int {
        switch f {
        case .all: return appState.agents.count
        case .working: return appState.agents.filter(\.isBusy).count
        case .waiting: return appState.agents.filter(\.isWaiting).count
        case .idle: return appState.agents.filter { !$0.isBusy && !$0.isWaiting }.count
        }
    }
}

@MainActor
private struct ActivityPanel: View {
    @Environment(AppState.self) private var appState
    @Binding var selected: String?

    var body: some View {
        let accent = appState.accent.color
        let items = appState.activityFeed.filter { selected == nil || $0.agent == selected }
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading("Live activity") {
                LiveDot(appState.hqLive ? .live : .error, size: 6, pulse: false).frame(width: 14, height: 14)
            }
            if let selected {
                HStack(spacing: 8) {
                    Text("Showing \(selected)").font(HUD.body(12, weight: .medium)).foregroundStyle(accent)
                    Spacer()
                    Button("Show all") { self.selected = nil }.buttonStyle(HUDButtonStyle(.quiet, accent: accent, height: 24))
                }
            } else {
                Text("Select an agent to follow just its activity.").font(HUD.body(12)).foregroundStyle(HUD.muted)
            }
            if items.isEmpty {
                Text(appState.hqLive ? "Nothing yet. Activity appears here as it happens." : "Waiting for the local server's live feed.")
                    .font(HUD.body(13)).foregroundStyle(HUD.muted)
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(items) { item in
                            HStack(alignment: .top, spacing: 10) {
                                VStack(spacing: 0) {
                                    AgentAvatar(item.agent, state: .idle, size: 22)
                                    Rectangle().fill(HUD.hairline).frame(width: 1).frame(maxHeight: .infinity)
                                }
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        Text(item.agent).font(HUD.mono(12, weight: .semibold))
                                        Spacer()
                                        Text(relativeTime(item.date)).font(HUD.body(11)).foregroundStyle(HUD.muted)
                                    }
                                    Text(item.line).font(HUD.body(12)).foregroundStyle(HUD.text2).lineLimit(3)
                                        .padding(.bottom, 12)
                                }
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { selected = item.agent }
                        }
                    }
                    .padding(.bottom, 18)
                }
                .scrollIndicators(.automatic)
                .scrollFade()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .panel(padding: 18)
    }
}
