import AppKit
import SwiftUI

@main
struct AgentWorkforceApp: App {
    @State private var appState = AppState()

    var body: some Scene {
        WindowGroup("Agent Workforce") {
            AppShell()
                .environment(appState)
                .frame(minWidth: 980, minHeight: 680)
                .task {
                    appState.start()
                    HQAutoApprover.shared.attach(appState)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1260, height: 820)
        .commands {
            CommandMenu("Workforce") {
                Button("Agents") { appState.currentNav = .agents }
                    .keyboardShortcut("1", modifiers: .command)
                Button("Setup Guide") { appState.currentNav = .setup }
                    .keyboardShortcut("2", modifiers: .command)
                Button("Settings") { appState.currentNav = .settings }
                    .keyboardShortcut("3", modifiers: .command)
                Divider()
                Button("Assign Work…") { appState.openAssignWork() }
                    .keyboardShortcut("n", modifiers: .command)
                Button("Hire Agent…") { appState.showHireSheet = true }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                Divider()
                Button("Run Interactive Demo") {
                    Task { await appState.runDemo() }
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])
            }
        }
    }
}
