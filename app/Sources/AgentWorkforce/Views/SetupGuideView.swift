import AppKit
import SwiftUI

@MainActor
struct SetupGuideView: View {
    @Environment(AppState.self) private var appState
    @State private var copiedTag: String? = nil

    var body: some View {
        let accent = appState.accent.color
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ScreenHeader(
                    eyebrow: "Getting Started",
                    title: "Setup Guide",
                    subtitle: "Run your own completely isolated local backend and AI workforce — no shared data, no secrets bundled."
                ) {
                    Button("Refresh Checks") {
                        Task { await appState.refreshNow() }
                    }
                    .buttonStyle(HUDButtonStyle(.secondary, accent: accent))

                    Button("Run Interactive Demo") {
                        Task { await appState.runDemo() }
                    }
                    .buttonStyle(HUDButtonStyle(.primary, accent: accent))
                    .disabled(!appState.hqReachable)
                }
                .reveal(0)

                readinessCard(accent: accent).reveal(0.05)

                VStack(alignment: .leading, spacing: 14) {
                    stepCard(
                        number: "01",
                        title: "Install backend dependencies",
                        summary: "Open Terminal in the AgentWorkforce folder. Requires Node.js 20 or newer.",
                        command: "cd server && npm install",
                        tag: "step1",
                        accent: accent
                    )

                    stepCard(
                        number: "02",
                        title: "Configure your own AI provider (private .env)",
                        summary: "Copy the example config and add your own Anthropic API key, Claude CLI login, or custom gateway URL. Your .env file is gitignored and never shared.",
                        command: "cp server/.env.example server/.env && open -e server/.env",
                        tag: "step2",
                        accent: accent,
                        bullets: [
                            "Option A (API Key): Set ANTHROPIC_API_KEY=sk-ant-... in server/.env",
                            "Option B (Claude Code CLI): Run `claude login` once and leave ANTHROPIC_API_KEY empty",
                            "Option C (Custom Gateway / Ollama / LiteLLM): Set ANTHROPIC_BASE_URL and ANTHROPIC_AUTH_TOKEN"
                        ]
                    )

                    stepCard(
                        number: "03",
                        title: "Start the local server (port 4877)",
                        summary: "The backend binds strictly to 127.0.0.1:4877 and stores your agents, logs, and workspace locally in server/data/.",
                        command: "cd server && npm start",
                        tag: "step3",
                        accent: accent
                    )

                    stepCard(
                        number: "04",
                        title: "Test approvals safely with the Interactive Demo",
                        summary: "Once the backend shows 'Backend Live' in the top bar, click 'Run Interactive Demo' above. It simulates two agents and triggers a real approval card without spending any API tokens.",
                        command: nil,
                        tag: "step4",
                        accent: accent,
                        bullets: [
                            "Safe Read-Only tools (Read, Glob, Grep) run automatically.",
                            "Shell commands (Bash) and file edits (Edit, Write) pause and wait for your Approve / Deny click.",
                            "Approve Modes hotkeys: ⌃⌥⌘A (safe allowlist) · ⌃⌥⌘L (approve-all) · ⌃⌥⌘S (stop) · ⌃⌥⌘Esc (emergency lock)."
                        ]
                    )

                    stepCard(
                        number: "05",
                        title: "Customise your team & workspace",
                        summary: "Use 'Hire Agent' on the Agents tab or edit Markdown files inside server/data/agents/. Change your active project folder anytime in Settings.",
                        command: nil,
                        tag: "step5",
                        accent: accent
                    )
                }
                .reveal(0.1)
            }
            .padding(.horizontal, 32)
            .padding(.top, 10)
            .padding(.bottom, 32)
        }
    }

    private func readinessCard(accent: Color) -> some View {
        let h = appState.health
        return VStack(alignment: .leading, spacing: 12) {
            SectionHeading("LIVE SYSTEM CHECK") {
                StatusChip(appState.hqReachable ? "Ready" : "Offline", state: appState.hqReachable ? .live : .error)
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 12)], spacing: 12) {
                checkTile(
                    title: "Local Backend",
                    detail: appState.hqReachable ? "Connected at \(appState.backendURLString)" : "Not reachable at \(appState.backendURLString)",
                    state: appState.hqReachable ? .live : .error
                )
                checkTile(
                    title: "AI Provider",
                    detail: h.map { $0.providerConfigured ? "Configured (\($0.providerMode))" : "Not configured — demo mode only" } ?? "Start backend to check",
                    state: (h?.providerConfigured ?? false) ? .live : .waiting
                )
                checkTile(
                    title: "Agents Roster",
                    detail: h.map { "\($0.agentCount) starter/custom agents loaded" } ?? "Waiting for backend",
                    state: (h?.agentCount ?? 0) > 0 ? .live : .idle
                )
                checkTile(
                    title: "Workspace Folder",
                    detail: h?.projectDir ?? "Configured in server/.env or Settings",
                    state: h != nil ? .live : .idle
                )
            }
        }
        .panel(padding: 16, glow: appState.hqReachable ? HUD.live : HUD.waiting)
    }

    private func checkTile(title: String, detail: String, state: LiveState) -> some View {
        HStack(alignment: .top, spacing: 10) {
            StatusDot(state.color, glow: false, size: 8)
                .padding(.top, 4)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(HUD.heading(13))
                Text(detail).font(HUD.mono(11)).foregroundStyle(HUD.muted).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(HUD.raised.opacity(0.65)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(HUD.hairline))
    }

    private func stepCard(
        number: String,
        title: String,
        summary: String,
        command: String?,
        tag: String,
        accent: Color,
        bullets: [String] = []
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(number)
                    .font(HUD.mono(11, weight: .bold))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(accent.opacity(0.14)))
                Text(title).font(HUD.heading(15))
                Spacer()
            }
            Text(summary).font(HUD.body(13)).foregroundStyle(HUD.text2)

            if !bullets.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(bullets, id: \.self) { bullet in
                        HStack(alignment: .top, spacing: 8) {
                            Text("•").foregroundStyle(accent)
                            Text(bullet).font(HUD.body(12)).foregroundStyle(HUD.muted)
                        }
                    }
                }
                .padding(.top, 2)
            }

            if let command {
                HStack(spacing: 10) {
                    Text(command)
                        .font(HUD.mono(12))
                        .foregroundStyle(HUD.text)
                        .textSelection(.enabled)
                    Spacer()
                    Button(copiedTag == tag ? "Copied" : "Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(command, forType: .string)
                        copiedTag = tag
                        Task {
                            try? await Task.sleep(nanoseconds: 1_500_000_000)
                            if copiedTag == tag { copiedTag = nil }
                        }
                    }
                    .buttonStyle(HUDButtonStyle(.secondary, accent: accent, height: 26))
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(HUD.terminal))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(HUD.hairline))
            }
        }
        .panel(padding: 16)
    }
}
