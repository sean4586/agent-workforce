import SwiftUI

@MainActor
struct HireAgentSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var description = ""
    @State private var model = "claude-sonnet-4-5"
    @State private var role = "worker"
    @State private var prompt = ""
    @State private var saving = false
    @State private var errorText: String?

    var body: some View {
        let accent = appState.accent.color
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Eyebrow("Roster")
                    Text("Hire Agent").font(HUD.heading(20))
                }
                Spacer()
                Button("Close") { dismiss() }
                    .buttonStyle(HUDButtonStyle(.quiet, height: 28))
            }

            field("Name (lowercase, e.g. data-analyst)", text: $name, mono: true)
            field("Short role description", text: $description)

            HStack(spacing: 12) {
                field("Model", text: $model, mono: true)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Role").font(HUD.body(12, weight: .medium)).foregroundStyle(HUD.text2)
                    Picker("Role", selection: $role) {
                        Text("Worker").tag("worker")
                        Text("Validator").tag("validator")
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 170)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("System prompt").font(HUD.body(12, weight: .medium)).foregroundStyle(HUD.text2)
                TextEditor(text: $prompt)
                    .font(HUD.body(13))
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .frame(minHeight: 110)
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
                Button(saving ? "Saving…" : "Save Agent") {
                    saving = true
                    errorText = nil
                    Task {
                        do {
                            try await appState.client.hireAgent(
                                name: name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                                description: description,
                                model: model,
                                role: role,
                                prompt: prompt
                            )
                            await appState.refreshNow()
                            dismiss()
                        } catch {
                            errorText = error.localizedDescription
                            saving = false
                        }
                    }
                }
                .buttonStyle(HUDButtonStyle(.primary, accent: accent, height: 32))
                .disabled(saving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 540)
        .background(HUD.card)
        .preferredColorScheme(.dark)
    }

    private func field(_ label: String, text: Binding<String>, mono: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(HUD.body(12, weight: .medium)).foregroundStyle(HUD.text2)
            TextField("", text: text)
                .textFieldStyle(.plain)
                .font(mono ? HUD.mono(12) : HUD.body(13))
                .padding(9)
                .background(RoundedRectangle(cornerRadius: 10).fill(HUD.terminal))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(HUD.hairline))
        }
    }
}
