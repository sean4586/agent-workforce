import SwiftUI

/// Shared screen header: eyebrow + luminous title + subtitle, with trailing controls.
struct ScreenHeader<Trailing: View>: View {
    let eyebrow: String
    let title: String
    let subtitle: String
    let trailing: Trailing

    init(eyebrow: String, title: String, subtitle: String, @ViewBuilder trailing: () -> Trailing) {
        self.eyebrow = eyebrow
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 7) {
                Eyebrow(eyebrow)
                Text(title).font(.system(size: 38, weight: .medium)).tracking(-1.3)
                Text(subtitle).font(HUD.body(13)).foregroundStyle(HUD.muted).lineLimit(2)
            }
            Spacer(minLength: 16)
            HStack(spacing: 10) { trailing }
        }
    }
}

extension ScreenHeader where Trailing == EmptyView {
    init(eyebrow: String, title: String, subtitle: String) {
        self.init(eyebrow: eyebrow, title: title, subtitle: subtitle) { EmptyView() }
    }
}

func relativeTime(_ date: Date) -> String {
    let sec = max(0, Int(Date().timeIntervalSince(date)))
    if sec < 5 { return "now" }
    if sec < 60 { return "\(sec)s ago" }
    let min = sec / 60
    if min < 60 { return "\(min)m ago" }
    let hr = min / 60
    if hr < 24 { return "\(hr)h ago" }
    return "\(hr / 24)d ago"
}
