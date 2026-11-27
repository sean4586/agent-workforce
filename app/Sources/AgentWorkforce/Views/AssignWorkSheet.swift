import SwiftUI

@MainActor
struct AssignWorkSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var target = "boss"
    @State private var prompt = ""
    @State private var sending = false
    @State private var errorText: String?

    var body: some View {
        let accent = appState.accent.color
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Eyebrow("Dispatch")
                    Text("Assign Work").font(HUD.heading(20))
                }
                Spacer()
                Button("Close") { dismiss() }
                    .buttonStyle(HUDButtonStyle(.quiet, height: 28))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Recipient").font(HUD.body(12, weight: .medium)).foregroundStyle(HUD.text2)
                Picker("Recipient", selection: $target) {
                    Text("Coordinator (delegates to team)").tag("boss")
                    ForEach(appState.agents.filter { $0.name != "boss" }) { agent in
                        Text("\(agent.displayName) — \(agent.role)").tag(agent.name)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Task brief").font(HUD.body(12, weight: .medium)).foregroundStyle(HUD.text2)
                TextEditor(text: $prompt)
                    .font(HUD.body(13))
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .frame(minHeight: 130)
                    .background(RoundedRectangle(cornerRadius: 10).fill(HUD.terminal))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(HUD.hairline))
            }

            if let errorText {
                Text(errorText).font(HUD.body(12)).foregroundStyle(HUD.dangerText)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(HUDButtonStyle(.quiet, height: 32))
                Button(sending ? "Sending…" : "Send Task") {
                    let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    sending = true
                    errorText = nil
                    Task {
                        do {
                            try await appState.sendCommand(trimmed, to: target)
                            dismiss()
                        } catch {
                            errorText = error.localizedDescription
                            sending = false
                        }
                    }
                }
                .buttonStyle(HUDButtonStyle(.primary, accent: accent, height: 32))
                .disabled(sending || prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 520)
        .background(HUD.card)
        .preferredColorScheme(.dark)
        .onAppear {
            target = appState.assignTargetAgent
        }
    }
}
