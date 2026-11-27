import Foundation

public struct AgentWorker: Codable, Identifiable, Sendable {
    public var id: String { name }
    public let name: String
    public let model: String
    public let status: String
    public let role: String
    public let description: String?
    public let color: String?

    public init(
        name: String,
        model: String,
        status: String = "idle",
        role: String = "worker",
        description: String? = nil,
        color: String? = nil
    ) {
        self.name = name
        self.model = model
        self.status = status
        self.role = role
        self.description = description
        self.color = color
    }

    private enum CodingKeys: String, CodingKey {
        case name, model, status, role, description, color
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        model = try container.decodeIfPresent(String.self, forKey: .model) ?? "claude-sonnet-4-5"
        description = try container.decodeIfPresent(String.self, forKey: .description)
        status = try container.decodeIfPresent(String.self, forKey: .status) ?? "idle"
        role = try container.decodeIfPresent(String.self, forKey: .role)
            ?? description
            ?? "worker"
        color = try container.decodeIfPresent(String.self, forKey: .color)
    }
}

public struct AgentWorkStats: Codable, Sendable {
    public let agent: String
    public let model: String?
    public let packagesInProgress: Int?
    public let utilisationPct: Double?
    public let toolCalls: Int

    private enum CodingKeys: String, CodingKey { case agent, model, packagesInProgress, utilisationPct, tools }
    private enum ToolKeys: String, CodingKey { case total }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        agent = try c.decode(String.self, forKey: .agent)
        model = try c.decodeIfPresent(String.self, forKey: .model)
        packagesInProgress = try c.decodeIfPresent(Int.self, forKey: .packagesInProgress)
        utilisationPct = try c.decodeIfPresent(Double.self, forKey: .utilisationPct)
        let tools = try? c.nestedContainer(keyedBy: ToolKeys.self, forKey: .tools)
        toolCalls = (try? tools?.decodeIfPresent(Int.self, forKey: .total)) ?? 0
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(agent, forKey: .agent)
    }
}

private struct WorkloadResponse: Decodable {
    struct Section: Decodable { let byAgent: [AgentWorkStats]? }
    let overall: Section?
}

public struct AgentsResponse: Codable, Sendable {
    public let agents: [AgentWorker]
    public let bossModel: String

    private enum CodingKeys: String, CodingKey {
        case agents, bossModel, boss_model
    }

    public init(agents: [AgentWorker], bossModel: String = "claude-sonnet-4-5") {
        self.agents = agents
        self.bossModel = bossModel
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        agents = try container.decodeIfPresent([AgentWorker].self, forKey: .agents) ?? []
        bossModel = try container.decodeIfPresent(String.self, forKey: .bossModel)
            ?? container.decodeIfPresent(String.self, forKey: .boss_model)
            ?? "claude-sonnet-4-5"
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(agents, forKey: .agents)
        try container.encode(bossModel, forKey: .bossModel)
    }
}

public struct BackendHealth: Codable, Sendable, Equatable {
    public let ok: Bool
    public let version: String
    public let port: Int
    public let projectDir: String
    public let bossModel: String
    public let providerConfigured: Bool
    public let providerMode: String
    public let claudeCliDetected: Bool
    public let agentCount: Int
    public let uptimeSec: Int
}

public struct HQEvent: Sendable {
    public enum Kind: Sendable {
        case status(agent: String, status: String)
        case activity(agent: String, line: String)
        case approval(agent: String, title: String)
        case bossReply(ok: Bool, title: String)
    }
    public let seq: Int
    public let date: Date
    public let kind: Kind
    public let replayed: Bool
    public var text: String? = nil
    public var command: String? = nil
    public var model: String? = nil
    public var costUsd: Double? = nil
}

public struct BossJob: Identifiable, Sendable {
    public let id: Int
    public let title: String
    public let source: String
    public let ok: Bool
    public let model: String?
    public let costUsd: Double?
    public let date: Date
}

public actor WorkforceClient {
    public static let defaultURLString = "http://127.0.0.1:4877"

    private var baseURL: URL
    private var wsURL: URL

    private var socket: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    public private(set) var statuses: [String: String] = [:]
    public private(set) var isLive = false
    public private(set) var recentJobs: [BossJob] = []
    public private(set) var approvalsState = ApprovalsState()
    private var events: [HQEvent] = []
    private var seq = 0
    private var lastCommandText: String?

    public init(urlString: String? = nil) {
        let urls = Self.resolveURLs(override: urlString)
        self.baseURL = urls.base
        self.wsURL = urls.ws
    }

    public static func resolveURLs(override: String? = nil) -> (base: URL, ws: URL) {
        let raw = override
            ?? ProcessInfo.processInfo.environment["AGENT_WORKFORCE_URL"]
            ?? Self.defaultURLString
        if let parsed = URL(string: raw), let host = parsed.host {
            let isSecure = parsed.scheme == "https" || parsed.scheme == "wss"
            let port = parsed.port ?? (isSecure ? 443 : 4877)
            let baseScheme = isSecure ? "https" : "http"
            let wsScheme = isSecure ? "wss" : "ws"
            let base = URL(string: "\(baseScheme)://\(host):\(port)") ?? URL(string: Self.defaultURLString)!
            let ws = URL(string: "\(wsScheme)://\(host):\(port)/ws") ?? URL(string: "ws://127.0.0.1:4877/ws")!
            return (base, ws)
        }
        return (URL(string: Self.defaultURLString)!, URL(string: "ws://127.0.0.1:4877/ws")!)
    }

    public func reconfigure(urlString: String) {
        let urls = Self.resolveURLs(override: urlString)
        guard urls.base != baseURL else { return }
        receiveTask?.cancel()
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        isLive = false
        statuses = [:]
        ApprovalsReducer.reduce(state: &approvalsState, event: .connectionReset)
        baseURL = urls.base
        wsURL = urls.ws
        ensureConnected()
    }

    public func fetchHealth() async throws -> BackendHealth {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/health"))
        request.timeoutInterval = 3
        let (data, _) = try await URLSession.shared.data(for: request)
        return try JSONDecoder().decode(BackendHealth.self, from: data)
    }

    public func fetchAgents() async throws -> (workers: [AgentWorker], bossModel: String) {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/agents"))
        request.timeoutInterval = 3
        let (data, _) = try await URLSession.shared.data(for: request)
        let res = try JSONDecoder().decode(AgentsResponse.self, from: data)
        return (res.agents, res.bossModel)
    }

    public func fetchWorkStats() async throws -> [String: AgentWorkStats] {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/workload"))
        request.timeoutInterval = 5
        let (data, _) = try await URLSession.shared.data(for: request)
        let res = try JSONDecoder().decode(WorkloadResponse.self, from: data)
        var byName: [String: AgentWorkStats] = [:]
        for stat in res.overall?.byAgent ?? [] { byName[stat.agent] = stat }
        return byName
    }

    public func saveSettings(projectDir: String, bossModel: String) async throws {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/settings"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "projectDir": projectDir,
            "bossModel": bossModel
        ])
        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
    }

    public func hireAgent(
        name: String,
        description: String,
        model: String,
        role: String,
        prompt: String
    ) async throws {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/agents"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "name": name,
            "description": description,
            "model": model,
            "role": role,
            "prompt": prompt
        ])
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            throw NSError(domain: "AgentWorkforce", code: 1, userInfo: [NSLocalizedDescriptionKey: msg ?? "Could not save agent"])
        }
    }

    public func deleteAgent(name: String) async throws {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/agents/\(name)"))
        request.httpMethod = "DELETE"
        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
    }

    public func runDemo() async throws {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/demo/run"))
        request.httpMethod = "POST"
        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
    }

    public func ensureConnected() {
        if let socket, socket.state == .running { return }
        receiveTask?.cancel()
        let task = URLSession.shared.webSocketTask(with: wsURL)
        task.maximumMessageSize = 8 * 1024 * 1024
        socket = task
        isLive = false
        ApprovalsReducer.reduce(state: &approvalsState, event: .connectionReset)
        recentJobs = []
        lastCommandText = nil
        task.resume()
        receiveTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let message = try await task.receive()
                    await self?.handle(message)
                } catch {
                    await self?.markDisconnected(task)
                    return
                }
            }
        }
    }

    private func markDisconnected(_ task: URLSessionWebSocketTask) {
        guard socket === task else { return }
        isLive = false
        ApprovalsReducer.reduce(state: &approvalsState, event: .connectionReset)
        socket = nil
    }

    private func handle(_ message: URLSessionWebSocketTask.Message) {
        let data: Data
        switch message {
        case .string(let text): data = Data(text.utf8)
        case .data(let raw): data = raw
        @unknown default: return
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = obj["type"] as? String else { return }
        let date = (obj["ts"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) } ?? Date()
        switch type {
        case "hello":
            if let map = obj["statuses"] as? [String: String] { statuses = map }
            var rawPendingList: [RawPendingApproval] = []
            if let pendingArr = obj["pending"] as? [[String: Any]] {
                for p in pendingArr {
                    guard let id = p["id"] as? String,
                          let agent = p["agent"] as? String,
                          let tool = p["tool"] as? String else { continue }
                    let inputRaw = (p["input"] as? [String: Any]) ?? [:]
                    let inputSendable = inputRaw.mapValues { AnySendableValue.fromAny($0) }
                    rawPendingList.append(RawPendingApproval(id: id, agent: agent, tool: tool, input: inputSendable))
                }
            }
            ApprovalsReducer.reduce(state: &approvalsState, event: .hello(pending: rawPendingList))
            isLive = true
        case "status":
            if let agent = obj["agent"] as? String, let status = obj["status"] as? String {
                if isLive { statuses[agent] = status }
                push(.status(agent: agent, status: status), date: date)
            }
        case "activity", "say":
            if let agent = obj["agent"] as? String,
               let line = (obj["line"] as? String) ?? (obj["text"] as? String) {
                push(.activity(agent: agent, line: Self.oneLine(Self.plain(line), max: 160)), date: date)
            }
        case "approval":
            if let id = obj["id"] as? String,
               let agent = obj["agent"] as? String,
               let tool = obj["tool"] as? String {
                let inputRaw = (obj["input"] as? [String: Any]) ?? [:]
                let inputSendable = inputRaw.mapValues { AnySendableValue.fromAny($0) }
                let title = obj["title"] as? String
                if isLive {
                    ApprovalsReducer.reduce(state: &approvalsState, event: .liveApproval(id: id, agent: agent, tool: tool, input: inputSendable, title: title, date: date))
                } else {
                    ApprovalsReducer.reduce(state: &approvalsState, event: .backlogApproval(id: id, agent: agent, tool: tool, input: inputSendable, title: title))
                }
                push(.approval(agent: agent, title: title ?? "\(agent) wants to use \(tool)"), date: date)
            }
        case "approval.resolved":
            if let id = obj["id"] as? String {
                let agent = (obj["agent"] as? String) ?? ""
                let approved = (obj["approved"] as? Bool) ?? false
                ApprovalsReducer.reduce(state: &approvalsState, event: .approvalResolved(id: id, agent: agent, approved: approved))
            }
        case "boss.command":
            lastCommandText = obj["text"] as? String
        case "boss.reply":
            let ok = (obj["ok"] as? Bool) ?? false
            let title = Self.jobTitle(from: (obj["text"] as? String) ?? "")
            seq += 1
            let job = BossJob(
                id: seq,
                title: title,
                source: "Workforce",
                ok: ok,
                model: obj["model"] as? String,
                costUsd: obj["costUsd"] as? Double,
                date: date
            )
            recentJobs.insert(job, at: 0)
            if recentJobs.count > 12 { recentJobs.removeLast(recentJobs.count - 12) }
            let answered = lastCommandText
            lastCommandText = nil
            push(.bossReply(ok: ok, title: title), date: date)
            if let last = events.indices.last {
                events[last].text = (obj["text"] as? String).map { String($0.prefix(120_000)) }
                events[last].command = answered
                events[last].model = obj["model"] as? String
                events[last].costUsd = obj["costUsd"] as? Double
            }
        default:
            break
        }
    }

    private func push(_ kind: HQEvent.Kind, date: Date) {
        seq += 1
        events.append(HQEvent(seq: seq, date: date, kind: kind, replayed: !isLive))
        if events.count > 400 { events.removeFirst(events.count - 400) }
    }

    public func events(after seq: Int) -> [HQEvent] {
        events.filter { $0.seq > seq }
    }

    static func plain(_ text: String) -> String {
        var t = text.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
        t = t.replacingOccurrences(of: #"(?m)^\s*#{1,6}\s*"#, with: "", options: .regularExpression)
        return t
    }

    static func oneLine(_ text: String, max: Int) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return flat.count > max ? String(flat.prefix(max - 1)) + "…" : flat
    }

    static func jobTitle(from text: String) -> String {
        var candidate: String?
        if let start = text.range(of: "**"), let end = text.range(of: "**", range: start.upperBound..<text.endIndex) {
            candidate = String(text[start.upperBound..<end.lowerBound])
        }
        if candidate == nil || candidate!.trimmingCharacters(in: .whitespaces).isEmpty {
            candidate = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                .first { !$0.isEmpty }
        }
        var title = candidate ?? "Job finished"
        title = title.replacingOccurrences(of: #"^[#>*\-\d.\s]+"#, with: "", options: .regularExpression)
        title = title.replacingOccurrences(of: "`", with: "").replacingOccurrences(of: "*", with: "")
        title = title.trimmingCharacters(in: CharacterSet(charactersIn: " :"))
        return oneLine(title.isEmpty ? "Job finished" : title, max: 80)
    }

    public func stop(agent: String) async throws {
        ensureConnected()
        guard let socket else { throw URLError(.notConnectedToInternet) }
        let payload = try JSONSerialization.data(withJSONObject: ["type": "stop", "agent": agent])
        try await socket.send(.string(String(decoding: payload, as: UTF8.self)))
    }

    public func command(_ text: String) async throws {
        ensureConnected()
        guard let socket else { throw URLError(.notConnectedToInternet) }
        let payload = try JSONSerialization.data(withJSONObject: ["type": "command", "text": text])
        try await socket.send(.string(String(decoding: payload, as: UTF8.self)))
    }

    public func assign(agent: String, brief: String) async throws {
        ensureConnected()
        guard let socket else { throw URLError(.notConnectedToInternet) }
        let payload = try JSONSerialization.data(withJSONObject: ["type": "assign", "agent": agent, "brief": brief])
        try await socket.send(.string(String(decoding: payload, as: UTF8.self)))
    }

    public func approve(id: String) async throws {
        ensureConnected()
        guard let socket else { throw URLError(.notConnectedToInternet) }
        ApprovalsReducer.reduce(state: &approvalsState, event: .userActionSent(id: id, action: .approve, date: Date()))
        let msg = HQApprovalMessage.encodeApprove(id: id)
        try await socket.send(.string(msg))

        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            await self?.checkApprovalTimeout(id: id)
        }
    }

    public func deny(id: String) async throws {
        ensureConnected()
        guard let socket else { throw URLError(.notConnectedToInternet) }
        ApprovalsReducer.reduce(state: &approvalsState, event: .userActionSent(id: id, action: .deny, date: Date()))
        let msg = HQApprovalMessage.encodeDeny(id: id)
        try await socket.send(.string(msg))

        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            await self?.checkApprovalTimeout(id: id)
        }
    }

    private func checkApprovalTimeout(id: String) {
        ApprovalsReducer.reduce(state: &approvalsState, event: .actionTimedOut(id: id))
    }
}
