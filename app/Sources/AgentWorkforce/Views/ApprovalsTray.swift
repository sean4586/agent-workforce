import SwiftUI

@MainActor
public struct ApprovalsTray: View {
    @Environment(AppState.self) private var appState
    @Environment(\.motionEnabled) private var motionEnabled
    @State private var isExpanded = true

    public init() {}

    public var body: some View {
        let pending = appState.pendingApprovals
        if !pending.isEmpty && appState.hqLive {
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    Circle()
                        .fill(HUD.waiting)
                        .frame(width: 8, height: 8)
                        .shadow(color: HUD.waiting.opacity(0.6), radius: 4)

                    Text("\(pending.count) \(pending.count == 1 ? "APPROVAL WAITING" : "APPROVALS WAITING")")
                        .font(HUD.mono(11, weight: .semibold))
                        .tracking(1.5)
                        .foregroundStyle(HUD.waiting)

                    Spacer()

                    Button {
                        if motionEnabled {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                                isExpanded.toggle()
                            }
                        } else {
                            isExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(isExpanded ? "Collapse" : "Expand")
                                .font(HUD.body(11, weight: .medium))
                            Image(systemName: isExpanded ? "chevron.down" : "chevron.up")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(HUD.muted)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                if isExpanded {
                    ScrollView(.horizontal) {
                        HStack(spacing: 14) {
                            ForEach(pending) { approval in
                                ApprovalCard(approval: approval)
                                    .frame(width: 340)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                    }
                    .scrollIndicators(.never)
                    .frame(maxHeight: 220)
                }
            }
            .background(RoundedRectangle(cornerRadius: 18).fill(HUD.card.opacity(0.95)))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(HUD.waiting.opacity(0.3), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.35), radius: 12, y: 4)
            .padding(.horizontal, 32)
            .padding(.bottom, 6)
        }
    }
}
