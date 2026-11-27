import SwiftUI

@MainActor
struct SettingsView: View {
    @Environment(AppState.self) private var appState
    @State private var urlDraft = ""
    @State private var projectDirDraft = ""
    @State private var bossModelDraft = ""
    @State private var saveMessage: String? = nil

    var body: some View {
        @Bindable var state = appState
        let accent = appState.accent.color

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ScreenHeader(
                    eyebrow: "Configuration",
                    title: "Settings",
                    subtitle: "Connect to your own local backend, pick your project folder, and customise appearance."
                )
                .reveal(0)

                // Connection
                VStack(alignment: .leading, spacing: 12) {
                    SectionHeading("LOCAL BACKEND")
                    HStack(spacing: 10) {
                        TextField("http://127.0.0.1:4877", text: $urlDraft)
                            .textFieldStyle(.plain)
                            .font(HUD.mono(13))
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 10).fill(HUD.terminal))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(HUD.hairline))
                        Button("Apply & Reconnect") {
                            appState.applyBackendURL(urlDraft)
                            saveMessage = "Reconnecting to \(urlDraft)…"
                        }
                        .buttonStyle(HUDButtonStyle(.primary, accent: accent, height: 34))
                    }
                    Text("Default is http://127.0.0.1:4877. Each user runs their own isolated backend and API keys.")
                        .font(HUD.body(12)).foregroundStyle(HUD.muted)
                }
                .panel(padding: 16)

                // Workspace & Coordinator Model
                VStack(alignment: .leading, spacing: 12) {
                    SectionHeading("WORKSPACE & COORDINATOR")
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Project Directory").font(HUD.body(12, weight: .medium)).foregroundStyle(HUD.text2)
                        TextField("/path/to/your/project", text: $projectDirDraft)
                            .textFieldStyle(.plain)
                            .font(HUD.mono(12))
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 10).fill(HUD.terminal))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(HUD.hairline))
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Coordinator Model").font(HUD.body(12, weight: .medium)).foregroundStyle(HUD.text2)
                        TextField("claude-sonnet-4-5", text: $bossModelDraft)
                            .textFieldStyle(.plain)
                            .font(HUD.mono(12))
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 10).fill(HUD.terminal))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(HUD.hairline))
                    }
                    HStack {
                        Button("Save to Backend") {
                            Task {
                                do {
                                    try await appState.client.saveSettings(
                                        projectDir: projectDirDraft,
                                        bossModel: bossModelDraft
                                    )
                                    await appState.refreshNow()
                                    saveMessage = "Saved workspace settings."
                                } catch {
                                    saveMessage = "Failed to save: \(error.localizedDescription)"
                                }
                            }
                        }
                        .buttonStyle(HUDButtonStyle(.secondary, accent: accent, height: 32))
                        .disabled(!appState.hqReachable)

                        if let saveMessage {
                            Text(saveMessage).font(HUD.body(12)).foregroundStyle(HUD.muted)
                        }
                        Spacer()
                    }
                }
                .panel(padding: 16)

                // Appearance
                VStack(alignment: .leading, spacing: 12) {
                    SectionHeading("APPEARANCE")
                    HStack(spacing: 10) {
                        ForEach(AccentTheme.allCases) { theme in
                            Button {
                                appState.accent = theme
                            } label: {
                                HStack(spacing: 6) {
                                    Circle().fill(theme.color).frame(width: 10, height: 10)
                                    Text(theme.rawValue.capitalized).font(HUD.body(12))
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(Capsule().fill(appState.accent == theme ? theme.color.opacity(0.2) : HUD.raised.opacity(0.6)))
                                .overlay(Capsule().strokeBorder(appState.accent == theme ? theme.color : HUD.hairline))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Toggle("Reduce background motion", isOn: $state.reduceMotion)
                        .font(HUD.body(13))
                        .toggleStyle(.switch)
                }
                .panel(padding: 16)
            }
            .padding(.horizontal, 32)
            .padding(.top, 10)
            .padding(.bottom, 32)
        }
        .onAppear {
            urlDraft = appState.backendURLString
            projectDirDraft = appState.health?.projectDir ?? ""
            bossModelDraft = appState.health?.bossModel ?? "claude-sonnet-4-5"
        }
        .onChange(of: appState.health) { _, h in
            if projectDirDraft.isEmpty, let dir = h?.projectDir { projectDirDraft = dir }
            if bossModelDraft.isEmpty, let m = h?.bossModel { bossModelDraft = m }
        }
    }
}
