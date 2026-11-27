import Foundation

/// Value types for arbitrary JSON inputs from Agent HQ tool calls.
public enum AnySendableValue: Sendable, Equatable, Codable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case object([String: AnySendableValue])
    case array([AnySendableValue])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let i = try? container.decode(Int.self) {
            self = .int(i)
        } else if let d = try? container.decode(Double.self) {
            self = .double(d)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let arr = try? container.decode([AnySendableValue].self) {
            self = .array(arr)
        } else if let obj = try? container.decode([String: AnySendableValue].self) {
            self = .object(obj)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown JSON value")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let s): try container.encode(s)
        case .int(let i): try container.encode(i)
        case .double(let d): try container.encode(d)
        case .bool(let b): try container.encode(b)
        case .object(let obj): try container.encode(obj)
        case .array(let arr): try container.encode(arr)
        case .null: try container.encodeNil()
        }
    }

    public var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    public static func fromAny(_ any: Any) -> AnySendableValue {
        if let str = any as? String { return .string(str) }
        if let num = any as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() { return .bool(num.boolValue) }
            if let intVal = Int(exactly: num) { return .int(intVal) }
            return .double(num.doubleValue)
        }
        if let dict = any as? [String: Any] {
            return .object(dict.mapValues { fromAny($0) })
        }
        if let arr = any as? [Any] {
            return .array(arr.map { fromAny($0) })
        }
        return .null
    }

    public func toCompactJSON() -> String {
        guard let data = try? JSONEncoder().encode(self),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }
}

public enum ApprovalAction: String, Sendable, Equatable {
    case approve
    case deny
}

public enum ApprovalResolutionStatus: Sendable, Equatable {
    case pending
    case sent(action: ApprovalAction, at: Date)
    case timedOut(error: String)
}

/// Parsed, structured input of an Agent HQ approval request.
public struct HQApprovalInput: Sendable, Equatable {
    public let tool: String
    public let raw: [String: AnySendableValue]

    public init(tool: String, raw: [String: AnySendableValue]) {
        self.tool = tool
        self.raw = raw
    }

    public var command: String? {
        raw["command"]?.stringValue
    }

    public var filePath: String? {
        raw["file_path"]?.stringValue ?? raw["path"]?.stringValue
    }

    public var content: String? {
        raw["content"]?.stringValue
    }

    public var oldString: String? {
        raw["old_string"]?.stringValue
    }

    public var newString: String? {
        raw["new_string"]?.stringValue
    }

    /// Literal monospaced text to present to the user.
    /// Never rendered as markdown or links.
    public var detailText: String {
        switch tool {
        case "Bash":
            if let cmd = command, !cmd.isEmpty {
                return cmd
            }
        case "Write":
            let path = filePath ?? "(unspecified path)"
            if let content = content {
                let preview = content.count > 400 ? String(content.prefix(400)) + "…" : content
                return "\(path)\n\n\(preview)"
            }
            return path
        case "Edit":
            let path = filePath ?? "(unspecified path)"
            var parts = [path]
            if let old = oldString {
                let oldPrev = old.count > 250 ? String(old.prefix(250)) + "…" : old
                parts.append("--- old\n\(oldPrev)")
            }
            if let new = newString {
                let newPrev = new.count > 250 ? String(new.prefix(250)) + "…" : new
                parts.append("+++ new\n\(newPrev)")
            }
            return parts.joined(separator: "\n\n")
        default:
            break
        }
        // Fallback: compact JSON
        let obj = AnySendableValue.object(raw)
        return obj.toCompactJSON()
    }
}

/// One live Agent HQ approval waiting for a user decision.
public struct HQApproval: Identifiable, Sendable, Equatable {
    public let id: String
    public let agent: String
    public let tool: String
    public let input: HQApprovalInput
    public let title: String
    public let date: Date

    public init(
        id: String,
        agent: String,
        tool: String,
        input: HQApprovalInput,
        title: String,
        date: Date = Date()
    ) {
        self.id = id
        self.agent = agent
        self.tool = tool
        self.input = input
        self.title = title
        self.date = date
    }
}

/// Pending approval item as decoded from `hello.pending`.
public struct RawPendingApproval: Sendable, Equatable {
    public let id: String
    public let agent: String
    public let tool: String
    public let input: [String: AnySendableValue]

    public init(id: String, agent: String, tool: String, input: [String: AnySendableValue]) {
        self.id = id
        self.agent = agent
        self.tool = tool
        self.input = input
    }
}

/// Protocol message encoding helper for Agent HQ WebSocket.
public enum HQApprovalMessage {
    public static func encodeApprove(id: String) -> String {
        encode(type: "approve", id: id)
    }

    public static func encodeDeny(id: String) -> String {
        encode(type: "deny", id: id)
    }

    private static func encode(type: String, id: String) -> String {
        // Deterministic JSON string
        "{\"id\":\"\(id)\",\"type\":\"\(type)\"}"
    }
}

/// Pure state for approvals.
public struct ApprovalsState: Sendable, Equatable {
    public var isLive: Bool
    public var pending: [HQApproval]
    public var backlogTitles: [String: String]
    public var sentStatus: [String: ApprovalResolutionStatus]

    public init(
        isLive: Bool = false,
        pending: [HQApproval] = [],
        backlogTitles: [String: String] = [:],
        sentStatus: [String: ApprovalResolutionStatus] = [:]
    ) {
        self.isLive = isLive
        self.pending = pending
        self.backlogTitles = backlogTitles
        self.sentStatus = sentStatus
    }

    public func status(for id: String) -> ApprovalResolutionStatus {
        sentStatus[id] ?? .pending
    }
}

/// Pure events handled by ApprovalsReducer.
public enum ApprovalsEvent: Sendable, Equatable {
    case connectionReset
    case backlogApproval(id: String, agent: String, tool: String, input: [String: AnySendableValue], title: String?)
    case hello(pending: [RawPendingApproval])
    case liveApproval(id: String, agent: String, tool: String, input: [String: AnySendableValue], title: String?, date: Date)
    case approvalResolved(id: String, agent: String, approved: Bool)
    case userActionSent(id: String, action: ApprovalAction, date: Date)
    case actionTimedOut(id: String)
}

/// Pure reducer for Agent HQ approvals.
public enum ApprovalsReducer {
    public static func reduce(state: inout ApprovalsState, event: ApprovalsEvent) {
        switch event {
        case .connectionReset:
            state.isLive = false
            state.pending = []
            state.backlogTitles = [:]
            state.sentStatus = [:]

        case let .backlogApproval(id, _, _, _, title):
            // Backlog before hello: never add to pending!
            // Cache title so hello.pending can reuse the rich title.
            if let title, !title.isEmpty {
                state.backlogTitles[id] = title
            }

        case let .hello(pending):
            state.isLive = true
            state.sentStatus = [:]
            // hello.pending is authoritative.
            state.pending = pending.map { raw in
                let title = state.backlogTitles[raw.id] ?? "\(raw.agent) wants to use \(raw.tool)"
                return HQApproval(
                    id: raw.id,
                    agent: raw.agent,
                    tool: raw.tool,
                    input: HQApprovalInput(tool: raw.tool, raw: raw.input),
                    title: title,
                    date: Date()
                )
            }
            state.backlogTitles = [:]

        case let .liveApproval(id, agent, tool, input, title, date):
            guard state.isLive else {
                if let title, !title.isEmpty {
                    state.backlogTitles[id] = title
                }
                return
            }
            let titleText = (title?.isEmpty == false) ? title! : "\(agent) wants to use \(tool)"
            let approval = HQApproval(
                id: id,
                agent: agent,
                tool: tool,
                input: HQApprovalInput(tool: tool, raw: input),
                title: titleText,
                date: date
            )
            if let idx = state.pending.firstIndex(where: { $0.id == id }) {
                state.pending[idx] = approval
            } else {
                state.pending.append(approval)
            }

        case let .approvalResolved(id, _, _):
            state.pending.removeAll { $0.id == id }
            state.sentStatus.removeValue(forKey: id)
            state.backlogTitles.removeValue(forKey: id)

        case let .userActionSent(id, action, date):
            if state.pending.contains(where: { $0.id == id }) {
                state.sentStatus[id] = .sent(action: action, at: date)
            }

        case let .actionTimedOut(id):
            if state.pending.contains(where: { $0.id == id }),
               case .sent = state.sentStatus[id] {
                state.sentStatus[id] = .timedOut(error: "No response from Agent HQ")
            }
        }
    }
}
