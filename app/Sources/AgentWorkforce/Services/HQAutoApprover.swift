import AppKit
import Carbon.HIToolbox
import Foundation

/// Built-in auto-approver for Agent Workforce:
/// - OFF / AUTO (safe read-only allowlist) / ALL (approve everything; risky requests tagged ⚠️ in the log).
/// - Runs for a timer (10–120 min) or "Never" (until stopped); Approve-All is never persisted, every launch starts OFF.
/// - Emergency stop locks it until unlocked. Hotkeys ⌃⌥⌘A start, ⌃⌥⌘L approve-all, ⌃⌥⌘S stop, ⌃⌥⌘Esc emergency.
@MainActor @Observable
public final class HQAutoApprover {
    public static let shared = HQAutoApprover()
    public static let maxMinutes = 120
    public static let durations = [10, 20, 30, 60, 120]

    public struct Entry: Identifiable, Equatable {
        public enum Kind: Equatable { case approved, manual, info, warning }
        public let id = UUID()
        public let date: Date
        public let kind: Kind
        public let text: String
    }

    public private(set) var on = false
    public private(set) var locked = false
    public private(set) var allMode = false
    public private(set) var until = Date.distantPast
    public private(set) var approvedCount = 0
    public private(set) var manual: [HQApproval] = []
    public private(set) var log: [Entry] = []
    public private(set) var hotkeyNote = ""
    public var neverMode: Bool {
        didSet {
            defaults.set(neverMode, forKey: "workforceApprover.neverMode")
            if on { until = neverMode ? .distantFuture : Date().addingTimeInterval(Double(minutes) * 60) }
        }
    }
    public private(set) var storedMinutes: Int
    public var minutes: Int {
        get { storedMinutes }
        set {
            storedMinutes = min(max(1, newValue), Self.maxMinutes)
            defaults.set(storedMinutes, forKey: "workforceApprover.minutes")
        }
    }

    @ObservationIgnored private weak var appState: AppState?
    @ObservationIgnored private var handled = Set<String>()
    @ObservationIgnored private var seenManual = Set<String>()
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var wasLive = false
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let logURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/AgentWorkforceApprover.log")
    @ObservationIgnored private var hotkeysRegistered = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.integer(forKey: "workforceApprover.minutes")
        storedMinutes = saved > 0 ? min(saved, Self.maxMinutes) : 30
        neverMode = defaults.bool(forKey: "workforceApprover.neverMode")
    }

    public func attach(_ state: AppState) {
        appState = state
        registerHotkeys()
    }

    public func start() {
        if locked {
            NSSound.beep()
            record(.warning, "Start refused: emergency lock is on (unlock first).")
            return
        }
        if on {
            if !neverMode {
                until = Date().addingTimeInterval(Double(minutes) * 60)
                record(.info, "Extended to \(minutes) min.")
            }
            return
        }
        on = true; approvedCount = 0; handled.removeAll(); seenManual.removeAll(); manual = []
        until = neverMode ? .distantFuture : Date().addingTimeInterval(Double(minutes) * 60)
        record(.info, "ON for \(neverMode ? "NEVER (until stopped)" : "\(minutes) min"), mode \(allMode ? "APPROVE-ALL" : "safe allowlist").")
        NSSound(named: "Tink")?.play()
        runLoop()
    }

    public func startAll() { setMode(all: true); start() }

    public func setMode(all: Bool) {
        guard all != allMode else { return }
        allMode = all
        record(.info, "Mode → \(all ? "APPROVE-ALL" : "safe allowlist").")
        handled.removeAll(); seenManual.removeAll()
    }

    public func stop(_ why: String) {
        guard on else { return }
        on = false; allMode = false
        loop?.cancel(); loop = nil
        manual = []
        record(.info, "OFF (\(why)); auto-approved \(approvedCount) this run.")
        NSSound(named: "Pop")?.play()
    }

    public func emergency() {
        locked = true
        stop("EMERGENCY STOP")
        record(.warning, "Emergency lock set.")
        NSSound(named: "Basso")?.play()
    }

    public func unlock() { locked = false; record(.info, "Unlocked.") }

    public var remaining: TimeInterval { neverMode ? .infinity : max(0, until.timeIntervalSinceNow) }

    public var statusText: String {
        if locked { return "⛔ LOCKED" }
        guard on else { return "⚪️ Auto off" }
        let left = Int(remaining.isFinite ? remaining : 0)
        let time = neverMode ? "NEVER" : "\(left / 60):\(String(format: "%02d", left % 60))"
        let sync = (appState?.hqLive ?? false) ? "" : " …"
        return "\(allMode ? "🔴 APPROVE ALL" : "🟢 AUTO") \(time)\(sync)\(manual.isEmpty ? "" : " ✋\(manual.count)")"
    }

    private func runLoop() {
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.on else { return }
                if !self.neverMode, Date() >= self.until { self.stop("timer expired"); return }
                self.tick()
                try? await Task.sleep(nanoseconds: 400_000_000)
            }
        }
    }

    private func tick() {
        guard let appState else { return }
        let live = appState.hqLive
        if live, !wasLive {
            handled.removeAll(); seenManual.removeAll()
            if approvedCount > 0 || !log.isEmpty { record(.info, "Synced with backend.") }
        }
        wasLive = live
        guard live else { return }
        let pending = appState.pendingApprovals
        manual = pending.filter { !decide($0).allow }
        for approval in pending where !handled.contains(approval.id) {
            let decision = decide(approval)
            let summary = Self.summary(approval)
            guard decision.allow else {
                if seenManual.insert(approval.id).inserted {
                    record(.manual, "MANUAL \(approval.id) \(approval.agent) \(approval.tool) [\(decision.reason)] :: \(summary)")
                }
                continue
            }
            handled.insert(approval.id)
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 400_000_000)
                guard let self, self.on, let state = self.appState, state.hqLive,
                      state.pendingApprovals.contains(where: { $0.id == approval.id }) else { return }
                if !self.neverMode, Date() >= self.until { self.stop("timer expired"); return }
                await state.approve(id: approval.id)
                self.approvedCount += 1
                self.record(decision.reason.contains("⚠️") ? .warning : .approved,
                            "APPROVED \(approval.id) \(approval.agent) \(approval.tool) [\(decision.reason)] :: \(summary)")
            }
        }
    }

    func decide(_ approval: HQApproval) -> HQApprovalPolicy.Decision {
        let input = approval.input.raw.mapValues(\.foundationValue)
        return allMode ? HQApprovalPolicy.evaluateAll(tool: approval.tool, input: input)
                       : HQApprovalPolicy.evaluate(tool: approval.tool, input: input)
    }

    static func summary(_ approval: HQApproval) -> String {
        String((approval.input.command ?? approval.input.filePath ?? approval.tool).prefix(300))
    }

    private func record(_ kind: Entry.Kind, _ text: String) {
        log.append(Entry(date: Date(), kind: kind, text: text))
        if log.count > 400 { log.removeFirst(log.count - 400) }
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(text)\n"
        if let handle = try? FileHandle(forWritingTo: logURL) {
            handle.seekToEndOfFile(); handle.write(Data(line.utf8)); try? handle.close()
        } else {
            try? line.write(to: logURL, atomically: true, encoding: .utf8)
        }
    }

    public func revealLog() {
        if !FileManager.default.fileExists(atPath: logURL.path) {
            try? "".write(to: logURL, atomically: true, encoding: .utf8)
        }
        NSWorkspace.shared.activateFileViewerSelecting([logURL])
    }

    private func registerHotkeys() {
        guard !hotkeysRegistered else { return }
        hotkeysRegistered = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hotkey = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &hotkey)
            Task { @MainActor in
                let approver = HQAutoApprover.shared
                switch hotkey.id {
                case 1: approver.start()
                case 2: approver.stop("hotkey")
                case 3: approver.emergency()
                case 4: approver.startAll()
                default: break
                }
            }
            return noErr
        }, 1, &spec, nil, nil)
        let mods = UInt32(controlKey | optionKey | cmdKey)
        var failed: [String] = []
        for (id, key, name) in [(UInt32(1), kVK_ANSI_A, "⌃⌥⌘A"), (2, kVK_ANSI_S, "⌃⌥⌘S"), (3, kVK_Escape, "⌃⌥⌘Esc"), (4, kVK_ANSI_L, "⌃⌥⌘L")] {
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(UInt32(key), mods, EventHotKeyID(signature: OSType(0x41574641), id: id), GetApplicationEventTarget(), 0, &ref)
            if status != noErr { failed.append(name) }
        }
        hotkeyNote = failed.isEmpty ? "" : "Hotkeys \(failed.joined(separator: " ")) are in use by another app. Use the buttons below."
    }
}

extension AnySendableValue {
    var foundationValue: Any {
        switch self {
        case .string(let value): return value
        case .int(let value): return value
        case .double(let value): return value
        case .bool(let value): return value
        case .object(let value): return value.mapValues(\.foundationValue)
        case .array(let value): return value.map(\.foundationValue)
        case .null: return NSNull()
        }
    }
}
