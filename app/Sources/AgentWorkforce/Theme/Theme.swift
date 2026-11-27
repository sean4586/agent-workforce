import AppKit
import SwiftUI

// Agent Workforce design system: "living operations centre".
// Near-black foundation, atmospheric light, layered glass panels with edge highlights.
// Cyan = the system accent. Violet = sparing secondary emphasis.
// Green / amber / red are reserved for real live / waiting / error states.

extension Color {
    init(hex: UInt, opacity: Double = 1.0) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}

extension Color {
    /// Blend toward another colour (works on macOS 14, unlike `Color.mix`).
    func mixed(with other: Color, amount: CGFloat) -> Color {
        let a = NSColor(self).usingColorSpace(.sRGB) ?? .white
        let b = NSColor(other).usingColorSpace(.sRGB) ?? .white
        return Color(nsColor: a.blended(withFraction: amount, of: b) ?? a)
    }
}

extension NSColor {
    convenience init(hex: UInt, alpha: CGFloat = 1.0) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}

/// The user-selectable accent (Settings → Appearance).
public enum AccentTheme: String, CaseIterable, Identifiable {
    case cyan = "Arc Cyan"
    case blue = "Electric Blue"
    case violet = "Violet"

    public var id: String { rawValue }

    public var hex: UInt {
        switch self {
        case .cyan: return 0x38D6FF
        case .blue: return 0x4D8DFF
        case .violet: return 0x9B7BFF
        }
    }

    /// Lighter tint of the accent for gradients and text highlights.
    public var lightHex: UInt {
        switch self {
        case .cyan: return 0x9BEBFF
        case .blue: return 0xA9C6FF
        case .violet: return 0xCDBDFF
        }
    }

    public var color: Color { Color(hex: hex) }
    public var light: Color { Color(hex: lightHex) }
    public var nsColor: NSColor { NSColor(hex: hex) }
}

public enum HUD {
    // Foundation
    public static let background = Color(hex: 0x080B11)
    public static let sidebar = Color(hex: 0x070B14)
    public static let card = Color(hex: 0x10151E)
    public static let raised = Color(hex: 0x19212D)
    public static let terminal = Color(hex: 0x04070D)
    public static let hairline = Color(red: 140 / 255, green: 200 / 255, blue: 1).opacity(0.10)
    public static let hairlineStrong = Color(red: 140 / 255, green: 200 / 255, blue: 1).opacity(0.20)

    // Secondary emphasis (sparingly)
    public static let violet = Color(hex: 0x8B6CFF)
    public static let magenta = Color(hex: 0xE06BFF)

    // Text
    public static let text = Color(hex: 0xEAF3FF)
    public static let text2 = Color(hex: 0xAEBFD3)
    public static let muted = Color(hex: 0x8A9DB5)
    public static let idle = Color(hex: 0x5D7088)

    // Real states only
    public static let live = Color(hex: 0x3DDC97)
    public static let waiting = Color(hex: 0xFFB547)
    public static let danger = Color(hex: 0xFF5C6C)
    public static let dangerText = Color(hex: 0xFF8A96)

    // Type (SF Pro / SF Mono). Nothing below 11pt.
    public static func display(_ size: CGFloat = 34) -> Font { .system(size: size, weight: .semibold, design: .default) }
    public static func title(_ size: CGFloat = 26) -> Font { .system(size: size, weight: .semibold) }
    public static func heading(_ size: CGFloat = 14) -> Font { .system(size: size, weight: .semibold) }
    public static func body(_ size: CGFloat = 13, weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }
    public static func mono(_ size: CGFloat = 12, weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight, design: .monospaced) }

    public static let radius: CGFloat = 22

    /// Identity colours for agent avatars: cool hues only, never the state colours.
    public static let identityPalette: [UInt] = [0x38D6FF, 0x4D8DFF, 0x8B6CFF, 0x2EC4C4, 0x6FA8FF, 0xB48CFF]
}

// MARK: - Motion

private struct MotionEnabledKey: EnvironmentKey { static let defaultValue = true }

extension EnvironmentValues {
    /// False when the system or the app asks for reduced motion.
    public var motionEnabled: Bool {
        get { self[MotionEnabledKey.self] }
        set { self[MotionEnabledKey.self] = newValue }
    }
}

// MARK: - Atmosphere

/// The app's backdrop: deep base, two pools of light, and a faint fine-line grid. Static (drawn once per size).
public struct Backdrop: View {
    let accent: Color
    public init(accent: Color) { self.accent = accent }

    public var body: some View {
        ZStack {
            HUD.background
            RadialGradient(colors: [accent.opacity(0.13), .clear], center: UnitPoint(x: 0.28, y: 0.0), startRadius: 0, endRadius: 760)
            RadialGradient(colors: [HUD.violet.opacity(0.10), .clear], center: UnitPoint(x: 1.0, y: 1.0), startRadius: 0, endRadius: 720)
            Canvas { context, size in
                let step: CGFloat = 56
                var grid = Path()
                var x: CGFloat = 0
                while x < size.width { grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: size.height)); x += step }
                var y: CGFloat = 0
                while y < size.height { grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: size.width, y: y)); y += step }
                context.stroke(grid, with: .color(Color.white.opacity(0.022)), lineWidth: 0.5)
            }
            .mask(RadialGradient(colors: [.white, .clear], center: UnitPoint(x: 0.4, y: 0.25), startRadius: 80, endRadius: 900))
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

// MARK: - Panels

/// Layered glass panel: gradient fill, lit top edge, optional glow for focus/activity.
public struct PanelModifier: ViewModifier {
    var padding: CGFloat
    var glow: Color?
    var emphasis: Bool

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: HUD.radius, style: .continuous)
        content
            .padding(padding)
            .background(
                shape.fill(LinearGradient(
                    colors: [Color(hex: emphasis ? 0x1A2638 : 0x141C28).opacity(0.96), Color(hex: 0x0E141E).opacity(0.98)],
                    startPoint: .top, endPoint: .bottom))
            )
            .overlay(
                shape.strokeBorder(LinearGradient(
                    colors: [Color.white.opacity(emphasis ? 0.16 : 0.11), (glow ?? Color.white).opacity(glow == nil ? 0.03 : 0.22), Color.white.opacity(0.02)],
                    startPoint: .top, endPoint: .bottom), lineWidth: 1)
            )
            .shadow(color: (glow ?? .clear).opacity(0.22), radius: glow == nil ? 0 : 22)
    }
}

extension View {
    public func panel(padding: CGFloat = 18, glow: Color? = nil, emphasis: Bool = false) -> some View {
        modifier(PanelModifier(padding: padding, glow: glow, emphasis: emphasis))
    }
    /// Kept for existing call sites.
    public func hudCard(padding: CGFloat = 18) -> some View { panel(padding: padding) }
}

/// Small uppercase label with an accent tick.
public struct Eyebrow: View {
    let text: String
    var color: Color = HUD.muted
    var tick: Color? = nil
    public init(_ text: String, color: Color = HUD.muted, tick: Color? = nil) {
        self.text = text
        self.color = color
        self.tick = tick
    }
    public var body: some View {
        HStack(spacing: 7) {
            if let tick { Capsule().fill(tick).frame(width: 2, height: 11).shadow(color: tick.opacity(0.8), radius: 3) }
            Text(text.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(1.3).foregroundStyle(color)
        }
    }
}

/// Small info icon that reveals an instant description popover on hover (plus native tooltip/accessibility).
public struct InfoHint: View {
    let text: String
    @State private var isHovering = false
    @Environment(\.accentColor) private var accent

    public init(_ text: String) { self.text = text }

    public var body: some View {
        Image(systemName: "info.circle")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(isHovering ? accent : HUD.muted)
            .frame(width: 18, height: 18)
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
            .popover(isPresented: $isHovering, arrowEdge: .top) {
                Text(text)
                    .font(HUD.body(12))
                    .foregroundStyle(HUD.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 260, alignment: .leading)
                    .padding(12)
                    .background(HUD.raised)
            }
            .help(text)
            .accessibilityLabel(text)
    }
}

/// Section heading with accent tick, optional hover hint, and optional trailing content.
public struct SectionHeading<Trailing: View>: View {
    @Environment(\.accentColor) private var envAccent
    let title: String
    let hint: String?
    let trailing: Trailing

    public init(_ title: String, hint: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.hint = hint
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(alignment: .center) {
            HStack(spacing: 8) {
                Capsule().fill(envAccent).frame(width: 2, height: 13).shadow(color: envAccent.opacity(0.8), radius: 3)
                Text(title).font(.system(size: 15, weight: .semibold)).tracking(-0.2).foregroundStyle(HUD.text)
                if let hint {
                    InfoHint(hint)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
    }
}

extension SectionHeading where Trailing == EmptyView {
    public init(_ title: String, hint: String? = nil) { self.init(title, hint: hint) { EmptyView() } }
}

private struct AccentColorKey: EnvironmentKey { static let defaultValue = AccentTheme.cyan.color }
extension EnvironmentValues {
    public var accentColor: Color {
        get { self[AccentColorKey.self] }
        set { self[AccentColorKey.self] = newValue }
    }
}

/// Page title: eyebrow + luminous title + subtitle.
public struct PageTitle: View {
    @Environment(\.accentColor) private var accent
    let eyebrow: String
    let title: String
    let subtitle: String
    public init(eyebrow: String, title: String, subtitle: String) {
        self.eyebrow = eyebrow
        self.title = title
        self.subtitle = subtitle
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Eyebrow(eyebrow, color: accent.opacity(0.9), tick: accent)
            Text(title)
                .font(HUD.display(30))
                .foregroundStyle(LinearGradient(colors: [HUD.text, accent.mixed(with: HUD.text, amount: 0.45)], startPoint: .leading, endPoint: .trailing))
            Text(subtitle).font(HUD.body(13)).foregroundStyle(HUD.muted)
        }
    }
}

// MARK: - Status

public enum LiveState {
    case live, waiting, idle, unknown, error

    public var color: Color {
        switch self {
        case .live: return HUD.live
        case .waiting: return HUD.waiting
        case .idle: return HUD.idle
        case .unknown, .error: return HUD.danger
        }
    }
    public var pulses: Bool { self == .live || self == .waiting }
}

public struct StatusDot: View {
    let color: Color
    var glow: Bool = true
    var size: CGFloat = 7
    public init(_ color: Color, glow: Bool = true, size: CGFloat = 7) {
        self.color = color
        self.glow = glow
        self.size = size
    }
    public var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .shadow(color: glow ? color.opacity(0.75) : .clear, radius: glow ? 4 : 0)
    }
}

/// A status dot that radiates a ring while the state is live or waiting (real state only).
public struct LiveDot: View {
    @Environment(\.motionEnabled) private var motion
    let state: LiveState
    var size: CGFloat = 8
    /// Radiate only for real activity (agents working/waiting); steady connection health stays still.
    var pulse: Bool = true

    public init(_ state: LiveState, size: CGFloat = 8, pulse: Bool = true) {
        self.state = state
        self.size = size
        self.pulse = pulse
    }

    public var body: some View {
        ZStack {
            if state.pulses && motion && pulse {
                PulseRing(color: NSColor(state.color), style: .radiate, duration: state == .waiting ? 2.2 : 1.5)
            }
            StatusDot(state.color, glow: state != .idle, size: size)
        }
        .frame(width: size * 2.6, height: size * 2.6)
    }
}

/// Agent identity: initials on a cool-hue tile; a ring shows live state.
public struct AgentAvatar: View {
    @Environment(\.motionEnabled) private var motion
    let name: String
    let state: LiveState
    var size: CGFloat = 32

    public init(_ name: String, state: LiveState, size: CGFloat = 32) {
        self.name = name
        self.state = state
        self.size = size
    }

    public var body: some View {
        let hue = Color(hex: HUD.identityPalette[abs(name.hashValueStable) % HUD.identityPalette.count])
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                .fill(LinearGradient(colors: [hue.opacity(0.32), hue.opacity(0.10)], startPoint: .topLeading, endPoint: .bottomTrailing))
            RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                .strokeBorder(hue.opacity(0.45), lineWidth: 1)
            Text(initials).font(.system(size: size * 0.36, weight: .semibold)).foregroundStyle(HUD.text)
        }
        .frame(width: size, height: size)
        .overlay {
            if state.pulses {
                if motion {
                    PulseRing(color: NSColor(state.color), style: .breathe, cornerRadius: size * 0.36, duration: 1.1, lineWidth: 1.6)
                        .padding(-5)
                } else {
                    RoundedRectangle(cornerRadius: size * 0.36, style: .continuous)
                        .strokeBorder(state.color, lineWidth: 1.6).padding(-4)
                }
            }
        }
    }

    private var initials: String {
        let cleaned = name.replacingOccurrences(of: "worker-", with: "").replacingOccurrences(of: "Claude-", with: "C ")
        let parts = cleaned.split(whereSeparator: { $0 == "-" || $0 == " " || $0 == "_" })
        let letters = parts.prefix(2).compactMap(\.first).map { String($0).uppercased() }
        return letters.joined().isEmpty ? "?" : letters.joined()
    }
}

extension String {
    /// Stable across launches (Swift's hashValue is randomised per process).
    var hashValueStable: Int {
        var h: UInt32 = 2166136261
        for b in utf8 { h = (h ^ UInt32(b)) &* 16777619 }
        return Int(h % 1_000_003)
    }
}

public struct Monogram: View {
    let text: String
    let tint: Color
    var size: CGFloat = 34
    public init(_ text: String, tint: Color, size: CGFloat = 34) {
        self.text = text
        self.tint = tint
        self.size = size
    }
    public var body: some View {
        Text(text)
            .font(.system(size: size * 0.38, weight: .bold))
            .foregroundStyle(HUD.background)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .fill(LinearGradient(colors: [tint.mixed(with: .white, amount: 0.25), tint], startPoint: .topLeading, endPoint: .bottomTrailing))
            )
            .overlay(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).strokeBorder(Color.white.opacity(0.25), lineWidth: 0.8))
    }
}

public struct KeyCap: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        Text(text)
            .font(HUD.mono(11))
            .foregroundStyle(HUD.text2)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(HUD.hairlineStrong, lineWidth: 1))
    }
}

/// Thin luminous meter for 0...1 values.
public struct MeterBar: View {
    let fraction: Double
    let color: Color
    var height: CGFloat = 4
    public init(_ fraction: Double, color: Color, height: CGFloat = 4) {
        self.fraction = fraction
        self.color = color
        self.height = height
    }
    public var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.06))
                Capsule()
                    .fill(LinearGradient(colors: [color.opacity(0.55), color], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(height, max(0, min(1, fraction)) * geo.size.width))
                    .shadow(color: color.opacity(0.6), radius: 4)
            }
        }
        .frame(height: height)
    }
}

/// Brief highlight when `since` is recent: used to make real events visible on rows.
public struct EventFlash: ViewModifier {
    @Environment(\.motionEnabled) private var motion
    let since: Date?
    let color: Color
    @State private var lit = false

    public func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: 10).fill(color.opacity(lit ? 0.16 : 0)))
            .onChange(of: since) { _, newValue in
                guard let newValue, Date().timeIntervalSince(newValue) < 3 else { return }
                if motion {
                    lit = true
                    withAnimation(.easeOut(duration: 1.4)) { lit = false }
                }
            }
    }
}

extension View {
    public func eventFlash(_ since: Date?, color: Color) -> some View { modifier(EventFlash(since: since, color: color)) }
}

// MARK: - Buttons

public struct HUDButtonStyle: ButtonStyle {
    public enum Kind { case primary, secondary, danger, quiet }
    let kind: Kind
    let accent: Color
    var height: CGFloat = 36

    public init(_ kind: Kind, accent: Color = AccentTheme.cyan.color, height: CGFloat = 36) {
        self.kind = kind
        self.accent = accent
        self.height = height
    }

    public func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return configuration.label
            .font(.system(size: 13, weight: kind == .primary || kind == .danger ? .semibold : .medium))
            .padding(.horizontal, 15)
            .frame(height: height)
            .foregroundStyle(foreground)
            .background(shape.fill(background).opacity(pressed ? 0.75 : 1))
            .overlay(shape.strokeBorder(border, lineWidth: 1))
            .shadow(color: kind == .primary ? accent.opacity(0.35) : .clear, radius: 10)
            .contentShape(shape)
    }

    private var foreground: Color {
        switch kind {
        case .primary: return HUD.background
        case .secondary: return HUD.text
        case .danger: return HUD.dangerText
        case .quiet: return HUD.text2
        }
    }
    private var background: AnyShapeStyle {
        switch kind {
        case .primary: return AnyShapeStyle(LinearGradient(colors: [accent.mixed(with: .white, amount: 0.2), accent], startPoint: .top, endPoint: .bottom))
        case .secondary: return AnyShapeStyle(LinearGradient(colors: [Color(hex: 0x16233B), Color(hex: 0x101A2D)], startPoint: .top, endPoint: .bottom))
        case .danger: return AnyShapeStyle(HUD.danger.opacity(0.09))
        case .quiet: return AnyShapeStyle(Color.clear)
        }
    }
    private var border: Color {
        switch kind {
        case .primary: return Color.white.opacity(0.25)
        case .secondary: return Color.white.opacity(0.12)
        case .danger: return HUD.danger.opacity(0.45)
        case .quiet: return HUD.hairline
        }
    }
}

/// Pill showing a real state, e.g. "Agent HQ live".
public struct StatusChip: View {
    let text: String
    let state: LiveState
    var pulse: Bool = true
    public init(_ text: String, state: LiveState, pulse: Bool = true) {
        self.text = text
        self.state = state
        self.pulse = pulse
    }
    public var body: some View {
        HStack(spacing: 6) {
            LiveDot(state, size: 6, pulse: pulse)
                .frame(width: 12, height: 12)
            Text(text).font(HUD.body(12, weight: .medium)).foregroundStyle(state == .idle ? HUD.text2 : HUD.text)
        }
        .padding(.leading, 6).padding(.trailing, 11)
        .frame(height: 28)
        .background(Capsule().fill(state.color.opacity(state == .idle ? 0.06 : 0.10)))
        .overlay(Capsule().strokeBorder(state.color.opacity(state == .idle ? 0.15 : 0.35), lineWidth: 1))
    }
}
