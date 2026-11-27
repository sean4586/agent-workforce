import AppKit
import Foundation
import SwiftUI

public struct HQAgent: Identifiable, Sendable, Equatable {
    public var id: String { name }
    public let name: String
    public let displayName: String
    public let model: String
    public let role: String
    public let status: String
    public let toolCalls: Int?
    public let utilisationPct: Double?

    public var isBusy: Bool { status == "working" || status == "meeting" }
    public var liveState: LiveState {
        switch status {
        case "working", "meeting": return .live
        case "waiting": return .waiting
        case "idle": return .idle
        default: return .unknown
        }
    }
    public var isWaiting: Bool { status == "waiting" }
    public var canStop: Bool { isBusy || isWaiting }
}

public struct ActivityItem: Identifiable, Sendable {
    public let id: Int
    public let agent: String
    public let line: String
    public let date: Date
}

public struct BrainEvent: Equatable, Sendable {
    public let id: Int
    public let path: [String]
    public let colorHex: UInt
}

public enum NavigationTab: String, CaseIterable, Identifiable, Sendable {
    case agents = "Agents"
    case setup = "Setup Guide"
    case settings = "Settings"

    public var id: String { rawValue }

    public var icon: String {
        switch self {
        case .agents: return "person.3.fill"
        case .setup: return "book.pages.fill"
        case .settings: return "slider.horizontal.3"
        }
    }
}

@MainActor @Observable
public final class AppState {
    public var currentNav: NavigationTab = .agents
    public var accent: AccentTheme {
        didSet { UserDefaults.standard.set(accent.rawValue, forKey: "workforce.accent") }
    }
    public var reduceMotion: Bool {
        didSet { UserDefaults.standard.set(reduceMotion, forKey: "workforce.reduceMotion") }
    }
    public var backendURLString: String {
        didSet { UserDefaults.standard.set(backendURLString, forKey: "workforce.backendURL") }
    }

    public private(set) var hqReachable = false
    public private(set) var hqLive = false
    public private(set) var health: BackendHealth?
    public private(set) var agents: [HQAgent] = []
    public private(set) var activityFeed: [ActivityItem] = []
    public private(set) var recentJobs: [BossJob] = []
    public private(set) var approvals = ApprovalsState()
    public private(set) var statusChangedAt: [String: Date] = [:]
    public private(set) var brainEvent: BrainEvent?
    public private(set) var agentStateMap: [String: String] = [:]
    public var fieldRipple: FieldRipple?

    public var showAssignSheet = false
    public var showHireSheet = false
    public var assignTargetAgent: String = "boss"
    public var haltError: String?
    public var statusBanner: String?

    public var pendingApprovals: [HQApproval] { approvals.pending }

    public var activityLevel: Double {
        let busy = agents.filter { $0.isBusy || $0.isWaiting }.count
        return min(1.0, Double(busy) * 0.35)
    }

    @ObservationIgnored public let client: WorkforceClient
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var lastSeq = 0
    @ObservationIgnored private var brainEventSeq = 0

    public init() {
        let savedAccent = UserDefaults.standard.string(forKey: "workforce.accent")
            .flatMap(AccentTheme.init(rawValue:)) ?? .cyan
        let savedMotion = UserDefaults.standard.bool(forKey: "workforce.reduceMotion")
        let savedURL = UserDefaults.standard.string(forKey: "workforce.backendURL")
            ?? ProcessInfo.processInfo.environment["AGENT_WORKFORCE_URL"]
            ?? WorkforceClient.defaultURLString

        self.accent = savedAccent
        self.reduceMotion = savedMotion
        self.backendURLString = savedURL
        self.client = WorkforceClient(urlString: savedURL)
    }

    public func start() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            guard let self else { return }
            await self.client.ensureConnected()
            var tick = 0
            while !Task.isCancelled {
                await self.syncOnce(fetchHTTP: tick % 4 == 0)
                tick += 1
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    public func applyBackendURL(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        backendURLString = trimmed
        Task {
            await client.reconfigure(urlString: trimmed)
            await syncOnce(fetchHTTP: true)
        }
    }

    public func refreshNow() async {
        await client.ensureConnected()
        await syncOnce(fetchHTTP: true)
    }

    public func pendingApproval(for agentName: String) -> HQApproval? {
        approvals.pending.first { $0.agent == agentName }
    }

    public func openAssignWork(for agentName: String = "boss") {
        assignTargetAgent = agentName
        showAssignSheet = true
    }

    public func openSetupGuide() {
        currentNav = .setup
    }

    public func sendCommand(_ text: String, to target: String = "boss") async throws {
        if target == "boss" {
            try await client.command(text)
        } else {
            try await client.assign(agent: target, brief: text)
        }
    }

    public func runDemo() async {
        do {
            try await client.runDemo()
            statusBanner = "Interactive demo started — watch the Agents tab for live activity and approval cards."
            currentNav = .agents
        } catch {
            statusBanner = "Could not start demo: backend is offline at \(backendURLString)."
        }
    }

    public func approve(id: String) async {
        do {
            try await client.approve(id: id)
            approvals = await client.approvalsState
        } catch {
            haltError = error.localizedDescription
        }
    }

    public func deny(id: String) async {
        do {
            try await client.deny(id: id)
            approvals = await client.approvalsState
        } catch {
            haltError = error.localizedDescription
        }
    }

    public func stopAgent(_ agent: String) async {
        do {
            try await client.stop(agent: agent)
        } catch {
            haltError = "Could not stop \(agent): \(error.localizedDescription)"
        }
    }

    public func emergencyHalt() async {
        await stopAgent("boss")
    }

    private func syncOnce(fetchHTTP: Bool) async {
        await client.ensureConnected()
        hqLive = await client.isLive
        approvals = await client.approvalsState
        recentJobs = await client.recentJobs
        let liveStatuses = await client.statuses

        // Drain new WS events
        let incoming = await client.events(after: lastSeq)
        for ev in incoming {
            lastSeq = max(lastSeq, ev.seq)
            switch ev.kind {
            case let .status(agent, status):
                if !ev.replayed {
                    statusChangedAt[agent] = ev.date
                    fireBrainPulse(agent: agent, hex: status == "waiting" ? 0xFFB020 : 0x38D6FF)
                }
            case let .activity(agent, line):
                let display = agent == "boss" ? "Coordinator" : agent
                activityFeed.insert(ActivityItem(id: ev.seq, agent: display, line: line, date: ev.date), at: 0)
                if activityFeed.count > 200 { activityFeed.removeLast(activityFeed.count - 200) }
                if !ev.replayed {
                    fireBrainPulse(agent: agent, hex: 0x38D6FF)
                }
            case let .approval(agent, title):
                let display = agent == "boss" ? "Coordinator" : agent
                activityFeed.insert(ActivityItem(id: ev.seq, agent: display, line: "Approval: \(title)", date: ev.date), at: 0)
                if activityFeed.count > 200 { activityFeed.removeLast(activityFeed.count - 200) }
                if !ev.replayed {
                    fireBrainPulse(agent: agent, hex: 0xFFB020)
                }
            case let .bossReply(ok, title):
                activityFeed.insert(ActivityItem(id: ev.seq, agent: "Coordinator", line: "\(ok ? "Completed" : "Failed"): \(title)", date: ev.date), at: 0)
                if activityFeed.count > 200 { activityFeed.removeLast(activityFeed.count - 200) }
            }
        }

        if fetchHTTP {
            do {
                async let h = client.fetchHealth()
                async let a = client.fetchAgents()
                async let w = client.fetchWorkStats()
                let (healthRes, agentsRes, statsMap) = try await (h, a, w)
                health = healthRes
                hqReachable = true

                var built: [HQAgent] = []
                let bossStatus = liveStatuses["boss"] ?? "idle"
                let bossStats = statsMap["boss"]
                built.append(HQAgent(
                    name: "boss",
                    displayName: "Coordinator",
                    model: agentsRes.bossModel,
                    role: "Lead Coordinator",
                    status: bossStatus,
                    toolCalls: bossStats?.toolCalls,
                    utilisationPct: bossStats?.utilisationPct
                ))
                for worker in agentsRes.workers {
                    let st = liveStatuses[worker.name] ?? worker.status
                    let ws = statsMap[worker.name]
                    built.append(HQAgent(
                        name: worker.name,
                        displayName: worker.name,
                        model: worker.model,
                        role: worker.description ?? worker.role,
                        status: st,
                        toolCalls: ws?.toolCalls,
                        utilisationPct: ws?.utilisationPct
                    ))
                }
                agents = built
                agentStateMap = Dictionary(uniqueKeysWithValues: built.map { ($0.name, $0.status) })
            } catch {
                hqReachable = false
                health = nil
            }
        } else if !liveStatuses.isEmpty, !agents.isEmpty {
            agents = agents.map { a in
                let st = liveStatuses[a.name] ?? a.status
                return HQAgent(
                    name: a.name,
                    displayName: a.displayName,
                    model: a.model,
                    role: a.role,
                    status: st,
                    toolCalls: a.toolCalls,
                    utilisationPct: a.utilisationPct
                )
            }
            agentStateMap = Dictionary(uniqueKeysWithValues: agents.map { ($0.name, $0.status) })
        }
    }

    private func fireBrainPulse(agent: String, hex: UInt) {
        brainEventSeq += 1
        brainEvent = BrainEvent(id: brainEventSeq, path: ["boss", agent], colorHex: hex)
    }
}
