import SwiftUI

@MainActor
public struct ApprovalCard: View {
    @Environment(AppState.self) private var appState
    @Environment(\.motionEnabled) private var motionEnabled
    let approval: HQApproval
    var inline: Bool = false
    var bordered: Bool = true
    @State private var isExpanded = false

    public init(approval: HQApproval, inline: Bool = false, bordered: Bool = true) {
        self.approval = approval
        self.inline = inline
        self.bordered = bordered
    }

    private var status: ApprovalResolutionStatus {
        appState.approvals.status(for: approval.id)
    }

    private var detailText: String {
        approval.input.detailText
    }

    private var isLongText: Bool {
        detailText.count > 160 || detailText.contains("\n\n") || detailText.split(separator: "\n").count > 3
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: inline ? 8 : 10) {
            HStack(spacing: 8) {
                AgentAvatar(approval.agent, state: .waiting, size: inline ? 26 : 30)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(approval.agent == "boss" ? "Coordinator" : approval.agent)
                            .font(HUD.heading(inline ? 12 : 13))
                            .foregroundStyle(HUD.text)
                            .lineLimit(1)
                        Text(approval.tool)
                            .font(HUD.mono(11, weight: .semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(HUD.waiting.opacity(0.18))
                            .foregroundStyle(HUD.waiting)
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                    }
                    Text(approval.title)
                        .font(HUD.body(11))
                        .foregroundStyle(HUD.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(relativeTime(approval.date))
                    .font(HUD.body(11))
                    .foregroundStyle(HUD.muted)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: detailText)
                    .font(HUD.mono(11))
                    .foregroundStyle(HUD.text)
                    .lineLimit(isExpanded ? nil : (inline ? 3 : 5))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if isLongText {
                    Button(isExpanded ? "Show less" : "Show all") {
                        if motionEnabled {
                            withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
                        } else {
                            isExpanded.toggle()
                        }
                    }
                    .buttonStyle(.plain)
                    .font(HUD.body(11, weight: .medium))
                    .foregroundStyle(HUD.waiting)
                    .padding(.top, 2)
                }
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8).fill(HUD.terminal))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(HUD.hairline))

            HStack(spacing: 8) {
                switch status {
                case .pending:
                    Button("Approve") {
                        Task { await appState.approve(id: approval.id) }
                    }
                    .buttonStyle(HUDButtonStyle(.primary, accent: HUD.waiting, height: inline ? 26 : 28))

                    Button("Deny") {
                        Task { await appState.deny(id: approval.id) }
                    }
                    .buttonStyle(HUDButtonStyle(.danger, height: inline ? 26 : 28))

                case .sent:
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Sent…").font(HUD.body(12)).foregroundStyle(HUD.muted)
                    }
                    .frame(height: inline ? 26 : 28)

                case let .timedOut(error):
                    VStack(alignment: .leading, spacing: 6) {
                        Text(error).font(HUD.body(11)).foregroundStyle(HUD.danger)
                        HStack(spacing: 8) {
                            Button("Approve") {
                                Task { await appState.approve(id: approval.id) }
                            }
                            .buttonStyle(HUDButtonStyle(.primary, accent: HUD.waiting, height: inline ? 26 : 28))

                            Button("Deny") {
                                Task { await appState.deny(id: approval.id) }
                            }
                            .buttonStyle(HUDButtonStyle(.danger, height: inline ? 26 : 28))
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(bordered ? (inline ? 10 : 12) : 0)
        .background {
            if bordered {
                RoundedRectangle(cornerRadius: 14).fill(HUD.raised.opacity(0.8))
            }
        }
        .overlay {
            if bordered {
                RoundedRectangle(cornerRadius: 14).strokeBorder(HUD.waiting.opacity(0.35), lineWidth: 1)
            }
        }
        .shadow(color: bordered ? HUD.waiting.opacity(0.08) : .clear, radius: 6)
    }
}
