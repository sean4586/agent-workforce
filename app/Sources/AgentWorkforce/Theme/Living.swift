import AppKit
import QuartzCore
import SwiftUI

// "Living" layer: everything that moves continuously runs as Core Animation in the render server,
// so the app's own CPU stays low. Intensity follows real activity (AppState.activityLevel);
// one-shot signals fire on real events (AppState.pulse).

/// A real event that should ripple through the interface.
/// A click on the empty backdrop: the network ripples out from this point.
public struct FieldRipple: Equatable, Sendable {
    public let id: Int
    public let point: CGPoint
}

public struct Pulse: Equatable, Sendable {
    public let id: Int
    public let colorHex: UInt
    public let strength: Double
}

// MARK: - Neural field backdrop

/// Full-window neural network: drifting light, faint filaments with signals flowing through them,
/// floating motes, and a bright signal racing along a nerve whenever a real event lands.
/// Same features as the Home orb, in this backdrop's own style: every real entity (agent, combo, model, provider)
/// owns a fixed neuron here (hashed from its id), real events streak along their real path, working/waiting
/// agents glow on their neuron, and the centre pool of light follows the measured voice level while voice is live.
struct NeuralField: NSViewRepresentable {
    let accent: NSColor
    let activity: Double
    let motion: Bool
    var event: BrainEvent? = nil
    var agentStates: [String: String] = [:]
    var ripple: FieldRipple? = nil

    func makeNSView(context: Context) -> NeuralFieldView {
        let v = NeuralFieldView()
        v.configure(accent: accent, motion: motion)
        return v
    }

    func updateNSView(_ v: NeuralFieldView, context: Context) {
        v.configure(accent: accent, motion: motion)
        v.setActivity(activity)
        if let event, event.id != v.lastEventID {
            v.lastEventID = event.id
            v.fire(path: event.path, color: NSColor(hex: event.colorHex))
        }
        v.setAgentStates(agentStates)
        if let ripple, ripple.id != v.lastRippleID {
            v.lastRippleID = ripple.id
            v.ripple(at: ripple.point)
        }
    }
}

final class NeuralFieldView: NSView {
    var lastEventID = -1
    var lastRippleID = -1
    private let glowLayer = CALayer()
    /// Energy pulsing through the filaments: the same nerves split into rings by distance from the centre, each
    /// glowing in turn so pulses ripple outward. Opacity-only animation (compositing, no re-stroking).
    private let energyLayer = CALayer()
    private var energyBands: [CAShapeLayer] = []
    private var energyBase: Float = 0.55
    private var agentStates: [String: String] = [:]
    private var agentGlows: [String: CALayer] = [:]
    private let blobs = [CAGradientLayer(), CAGradientLayer(), CAGradientLayer()]
    private let filaments = CAShapeLayer()
    private let signalLayer = CALayer()
    private var signals: [CALayer] = []
    private let emitter = CAEmitterLayer()
    private var nodes: [CGPoint] = []
    private var edgePaths: [CGPath] = []
    private var adjacency: [[Int]] = []
    private var accent = NSColor(hex: 0x38D6FF)
    private var motion = true
    private var builtSize: CGSize = .zero
    private var activity: Double = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer = CALayer()
        layer?.masksToBounds = true
        for b in blobs {
            b.type = .radial
            b.startPoint = CGPoint(x: 0.5, y: 0.5)
            b.endPoint = CGPoint(x: 1, y: 1)
            layer?.addSublayer(b)
        }
        filaments.fillColor = nil
        filaments.lineCap = .round
        filaments.lineWidth = 0.8
        layer?.addSublayer(filaments)
        layer?.addSublayer(energyLayer)
        layer?.addSublayer(glowLayer)
        layer?.addSublayer(signalLayer)
        layer?.addSublayer(emitter)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var isFlipped: Bool { true }

    func configure(accent: NSColor, motion: Bool) {
        let changed = accent != self.accent || motion != self.motion
        self.accent = accent
        self.motion = motion
        if changed { builtSize = .zero; needsLayout = true }
    }

    override func layout() {
        super.layout()
        guard bounds.width > 10, bounds.size != builtSize else { return }
        builtSize = bounds.size
        rebuild()
    }

    func setActivity(_ level: Double) {
        let level = max(0, min(1, level))
        guard abs(level - activity) > 0.04 || level == 0 else { return }
        activity = level
        // Signals travel faster and more of them run as real activity rises.
        signalLayer.speed = Float(1 + level * 2)
        let visible = 12 + Int(level * Double(max(0, signals.count - 12)))
        for (i, s) in signals.enumerated() { s.isHidden = i >= visible }
        emitter.birthRate = Float(1 + level * 2)
        // Live telemetry drives the energy: faster, brighter pulses as real activity rises.
        energyLayer.speed = Float(1 + level * 2.5)
        energyBase = Float(0.55 + level * 0.45)
        energyLayer.opacity = energyBase
    }

    private func rebuild() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let w = bounds.width, h = bounds.height

        // Pools of light.
        let blobSpecs: [(CGPoint, CGFloat, NSColor, CGFloat)] = [
            (CGPoint(x: w * 0.25, y: h * 0.05), 900, accent, 0.16),
            (CGPoint(x: w * 0.95, y: h * 0.95), 820, NSColor(hex: 0x8B6CFF), 0.13),
            (CGPoint(x: w * 0.6, y: h * 0.45), 700, accent, 0.06)
        ]
        for (i, (center, size, color, alpha)) in blobSpecs.enumerated() {
            let b = blobs[i]
            b.colors = [color.withAlphaComponent(alpha).cgColor, color.withAlphaComponent(0).cgColor]
            b.bounds = CGRect(x: 0, y: 0, width: size, height: size)
            b.position = center
            b.removeAllAnimations()
        }

        // Neurons on a jittered grid (seeded, so the network is stable), joined to near neighbours.
        var rng = SeededRandom(seed: 7)
        nodes = []
        let cols = 9, rows = 6
        for r in 0..<rows {
            for c in 0..<cols {
                let x = (CGFloat(c) + 0.5 + CGFloat(rng.next() - 0.5) * 0.8) / CGFloat(cols) * w
                let y = (CGFloat(r) + 0.5 + CGFloat(rng.next() - 0.5) * 0.8) / CGFloat(rows) * h
                nodes.append(CGPoint(x: x, y: y))
            }
        }
        adjacency = Array(repeating: [], count: nodes.count)
        edgePaths = []
        let path = CGMutablePath()
        for i in nodes.indices {
            let near = nodes.indices.filter { $0 != i }.sorted { dist(nodes[i], nodes[$0]) < dist(nodes[i], nodes[$1]) }.prefix(3)
            for j in near where j > i || !adjacency[j].contains(i) {
                if adjacency[i].contains(j) { continue }
                adjacency[i].append(j)
                adjacency[j].append(i)
                let ctrl = control(nodes[i], nodes[j], bend: CGFloat(rng.next() - 0.5) * 0.5)
                path.move(to: nodes[i])
                path.addQuadCurve(to: nodes[j], control: ctrl)
                let edge = CGMutablePath()
                edge.move(to: nodes[i])
                edge.addQuadCurve(to: nodes[j], control: ctrl)
                edgePaths.append(edge)
            }
            path.addEllipse(in: CGRect(x: nodes[i].x - 1.5, y: nodes[i].y - 1.5, width: 3, height: 3))
        }
        filaments.frame = bounds
        filaments.path = path
        filaments.strokeColor = accent.withAlphaComponent(0.07).cgColor
        buildEnergy(center: CGPoint(x: w / 2, y: h / 2))
        // Signals: small glowing sprites travelling along nerves. Moving sprites only costs compositing,
        // unlike re-stroking the whole network every frame.
        signalLayer.frame = bounds
        signals.forEach { $0.removeFromSuperlayer() }
        signals = []
        if motion, !edgePaths.isEmpty {
            let sprite = Self.tintedDot(accent)
            for k in 0..<36 {
                let s = CALayer()
                s.contents = sprite
                let size: CGFloat = k % 5 == 0 ? 11 : 7
                s.bounds = CGRect(x: 0, y: 0, width: size, height: size)
                s.opacity = 0
                let edge = edgePaths[Int(rng.next() * Double(edgePaths.count)) % edgePaths.count]
                let travel = CAKeyframeAnimation(keyPath: "position")
                travel.path = edge
                travel.calculationMode = .paced
                travel.autoreverses = k % 2 == 0
                let fade = CAKeyframeAnimation(keyPath: "opacity")
                fade.values = [0, 0.9, 0.9, 0]
                fade.keyTimes = [0, 0.15, 0.8, 1]
                let group = CAAnimationGroup()
                group.animations = [travel, fade]
                group.duration = 2.2 + rng.next() * 2.6
                group.repeatCount = .infinity
                group.timeOffset = rng.next() * group.duration
                group.preferredFrameRateRange = Self.ambientRate
                s.add(group, forKey: "signal")
                signalLayer.addSublayer(s)
                signals.append(s)
            }
        }

        // Floating motes.
        emitter.frame = bounds
        emitter.emitterPosition = CGPoint(x: w / 2, y: h / 2)
        emitter.emitterSize = CGSize(width: w, height: h)
        emitter.emitterShape = .rectangle
        emitter.renderMode = .additive
        let mote = CAEmitterCell()
        mote.contents = Self.dotImage
        mote.birthRate = motion ? 3 : 0
        mote.lifetime = 14
        mote.lifetimeRange = 5
        mote.velocity = 7
        mote.velocityRange = 6
        mote.emissionRange = .pi * 2
        mote.scale = 0.10
        mote.scaleRange = 0.06
        mote.alphaSpeed = -0.06
        mote.color = accent.withAlphaComponent(0.6).cgColor
        emitter.emitterCells = [mote]
        glowLayer.frame = bounds
        CATransaction.commit()
        setActivity(activity)
        // Neuron positions changed: re-place agent glows.
        agentGlows.values.forEach { $0.removeFromSuperlayer() }
        agentGlows = [:]
        let states = agentStates
        agentStates = [:]
        setAgentStates(states)
    }

    // MARK: Energy

    /// Ambient backdrop animation runs at 30 fps max: slow motion doesn't need 120 Hz, and every backdrop frame
    /// makes WindowServer re-composite the whole window (measured ~60% WindowServer before this cap).
    static let ambientRate = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)

    private func buildEnergy(center: CGPoint) {
        energyBands.forEach { $0.removeFromSuperlayer() }
        energyBands = []
        energyLayer.sublayers?.forEach { $0.removeFromSuperlayer() }
        energyLayer.frame = bounds
        // Energy pulsing outward through the real nerves: rings of filaments by distance from the centre glow in
        // turn. Opacity-only (no masks, no offscreen passes), capped at 30 fps.
        let bandCount = 4
        let maxR = hypot(bounds.width, bounds.height) / 2
        let paths = (0..<bandCount).map { _ in CGMutablePath() }
        for edge in edgePaths {
            let box = edge.boundingBoxOfPath
            let r = hypot(box.midX - center.x, box.midY - center.y)
            paths[min(bandCount - 1, Int(r / maxR * CGFloat(bandCount)))].addPath(edge)
        }
        let period = 3.0
        for (k, path) in paths.enumerated() {
            let band = CAShapeLayer()
            band.frame = bounds
            band.path = path
            band.fillColor = nil
            band.lineCap = .round
            band.lineWidth = 1.6
            band.strokeColor = accent.withAlphaComponent(0.7).cgColor
            band.opacity = motion ? 0 : 0.2
            if motion {
                let pulse = CAKeyframeAnimation(keyPath: "opacity")
                pulse.values = [0, 1, 0, 0]
                pulse.keyTimes = [0, 0.15, 0.45, 1]
                pulse.duration = period
                pulse.repeatCount = .infinity
                pulse.timeOffset = period - Double(k) * period / Double(bandCount) * 0.7   // ripple outward
                pulse.preferredFrameRateRange = Self.ambientRate
                band.add(pulse, forKey: "energy")
            }
            energyLayer.addSublayer(band)
            energyBands.append(band)
        }
        energyLayer.opacity = energyBase
    }

    /// A real event surges energy through the whole network for a moment.
    private func surgeEnergy() {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = 1
        a.toValue = energyBase
        a.duration = 1.4
        a.timingFunction = CAMediaTimingFunction(name: .easeOut)
        energyLayer.add(a, forKey: "surge")
    }

    /// Click ripple: a ring of energy expands from the point, lighting the real nerves as it passes, and nearby
    /// neurons flare in order of distance. Compositing-only animations; everything is removed when done.
    func ripple(at point: CGPoint) {
        let reach: CGFloat = 340
        // Neurons flare as the wave reaches them.
        for p in nodes {
            let d = hypot(p.x - point.x, p.y - point.y)
            guard d < reach else { continue }
            flash(at: p, color: accent, delay: motion ? Double(d / reach) * 0.9 : 0)
        }
        guard motion else { return }
        let lit = CAShapeLayer()
        lit.frame = bounds
        let all = CGMutablePath()
        edgePaths.forEach { all.addPath($0) }
        lit.path = all
        lit.fillColor = nil
        lit.lineCap = .round
        lit.lineWidth = 2.2
        lit.strokeColor = accent.cgColor
        let ring = CAGradientLayer()
        ring.type = .radial
        ring.startPoint = CGPoint(x: 0.5, y: 0.5)
        ring.endPoint = CGPoint(x: 1, y: 1)
        ring.colors = [NSColor.white.withAlphaComponent(0.25).cgColor, NSColor.clear.cgColor, NSColor.white.cgColor, NSColor.clear.cgColor]
        ring.locations = [0, 0.6, 0.85, 1]
        ring.bounds = CGRect(x: 0, y: 0, width: reach * 2.4, height: reach * 2.4)
        ring.position = point
        let mask = CALayer()
        mask.frame = bounds
        mask.addSublayer(ring)
        lit.mask = mask
        // A visible shock ring on top for tactile feedback.
        let shock = CAShapeLayer()
        shock.frame = bounds
        shock.path = CGPath(ellipseIn: CGRect(x: point.x - 10, y: point.y - 10, width: 20, height: 20), transform: nil)
        shock.fillColor = nil
        shock.strokeColor = accent.withAlphaComponent(0.7).cgColor
        shock.lineWidth = 1.5
        layer?.addSublayer(lit)
        layer?.addSublayer(shock)

        let duration = 1.3
        CATransaction.begin()
        CATransaction.setCompletionBlock { lit.removeFromSuperlayer(); shock.removeFromSuperlayer() }
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 0.02
        grow.toValue = 1
        grow.duration = duration
        grow.timingFunction = CAMediaTimingFunction(name: .easeOut)
        grow.fillMode = .forwards
        grow.isRemovedOnCompletion = false
        ring.add(grow, forKey: "ripple")
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = duration
        fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
        fade.fillMode = .forwards
        fade.isRemovedOnCompletion = false
        lit.add(fade, forKey: "fade")
        // Shock ring: expand around the click point (scale about its own centre).
        shock.bounds = bounds
        shock.anchorPoint = CGPoint(x: point.x / max(1, bounds.width), y: point.y / max(1, bounds.height))
        shock.position = point
        let shockGrow = CABasicAnimation(keyPath: "transform.scale")
        shockGrow.fromValue = 1
        shockGrow.toValue = 14
        shockGrow.duration = duration * 0.8
        shockGrow.timingFunction = CAMediaTimingFunction(name: .easeOut)
        let shockFade = CABasicAnimation(keyPath: "opacity")
        shockFade.fromValue = 0.8
        shockFade.toValue = 0
        shockFade.duration = duration * 0.8
        let g = CAAnimationGroup()
        g.animations = [shockGrow, shockFade]
        g.duration = duration * 0.8
        g.fillMode = .forwards
        g.isRemovedOnCompletion = false
        shock.add(g, forKey: "shock")
        CATransaction.commit()
        surgeEnergy()
    }

    var energyBandCount: Int { energyBands.count }   // number of travelling energy waves
    var energyIntensity: Float { energyBase }

    // MARK: Real activity

    /// The neuron an entity owns: fixed for its id, so the same agent/provider always lights the same place.
    private static func stableHash(_ s: String) -> UInt64 {
        var h: UInt64 = 14695981039346656037
        for b in s.utf8 {
            h ^= UInt64(b)
            h &*= 1099511628211
        }
        return h
    }

    func slot(for id: String) -> Int? {
        guard !nodes.isEmpty else { return nil }
        return Int(Self.stableHash(id) % UInt64(nodes.count))
    }

    /// Shortest chain of nerves between two neurons, so streaks follow the filaments.
    func route(from a: Int, to b: Int) -> [Int] {
        guard a != b else { return [a] }
        var prev = [Int: Int]()
        var queue = [a]
        var seen: Set<Int> = [a]
        while !queue.isEmpty {
            let n = queue.removeFirst()
            if n == b { break }
            for m in adjacency[n] where !seen.contains(m) { seen.insert(m); prev[m] = n; queue.append(m) }
        }
        guard seen.contains(b) else { return [a, b] }
        var chain = [b]
        while let p = prev[chain.last!] { chain.append(p) }
        return chain.reversed()
    }

    /// A real event: a bright signal races along its real path (entity → entity → …) through the network.
    func fire(path ids: [String], color: NSColor) {
        let slots = ids.compactMap(slot(for:))
        guard let first = slots.first else { return }
        surgeEnergy()
        var chain = [first]
        for s in slots.dropFirst() { chain += route(from: chain.last!, to: s).dropFirst() }
        guard chain.count > 1 else { return }
        streak(chain, color: color, duration: motion ? min(2.4, 0.35 * Double(chain.count) + 0.5) : 0.6)
        if let last = slots.last { flash(at: nodes[last], color: color, delay: motion ? 0.35 * Double(chain.count) : 0) }
    }

    private func flash(at p: CGPoint, color: NSColor, delay: Double) {
        let dot = CALayer()
        dot.contents = Self.tintedDot(color)
        dot.bounds = CGRect(x: 0, y: 0, width: 22, height: 22)
        dot.position = p
        dot.opacity = 0
        glowLayer.addSublayer(dot)
        let a = CAKeyframeAnimation(keyPath: "opacity")
        a.values = [0, 1, 0]
        a.keyTimes = [0, 0.2, 1]
        a.duration = 1.0
        a.beginTime = CACurrentMediaTime() + delay
        a.fillMode = .both
        CATransaction.begin()
        CATransaction.setCompletionBlock { dot.removeFromSuperlayer() }
        dot.add(a, forKey: "flash")
        CATransaction.commit()
    }

    /// Working (green) / waiting (amber) agents glow on their neuron; idle agents don't.
    func setAgentStates(_ states: [String: String]) {
        guard states != agentStates else { return }
        agentStates = states
        for (name, glow) in agentGlows where !Self.isActive(states[name]) {
            glow.removeFromSuperlayer()
            agentGlows[name] = nil
        }
        for (name, status) in states where Self.isActive(status) {
            guard let i = slot(for: "agent:\(name)") else { continue }
            let color = status == "waiting" ? NSColor(hex: 0xFFB547) : NSColor(hex: 0x3DDC97)
            let glow = agentGlows[name] ?? CALayer()
            glow.contents = Self.tintedDot(color)
            glow.bounds = CGRect(x: 0, y: 0, width: 18, height: 18)
            glow.position = nodes[i]
            guard agentGlows[name] == nil else { continue }
            glowLayer.addSublayer(glow)
            agentGlows[name] = glow
            if motion {
                let breathe = CABasicAnimation(keyPath: "opacity")
                breathe.fromValue = 0.4
                breathe.toValue = 1
                breathe.duration = 1.1
                breathe.autoreverses = true
                breathe.repeatCount = .infinity
                glow.add(breathe, forKey: "breathe")
            }
        }
    }

    static func isActive(_ status: String?) -> Bool { status == "working" || status == "meeting" || status == "waiting" }
    var activeAgentGlowNames: Set<String> { Set(agentGlows.keys) }
    var neuronCount: Int { nodes.count }

    /// The original streak look: a bright signal racing along a chain of nerves.
    private func streak(_ chain: [Int], color: NSColor, duration: Double) {
        let path = CGMutablePath()
        path.move(to: nodes[chain[0]])
        for k in 1..<chain.count { path.addLine(to: nodes[chain[k]]) }

        let streak = CAShapeLayer()
        streak.frame = bounds
        streak.path = path
        streak.fillColor = nil
        streak.strokeColor = color.withAlphaComponent(0.85).cgColor
        streak.lineWidth = 1.6
        streak.lineCap = .round
        streak.shadowColor = color.cgColor
        streak.shadowRadius = 6
        streak.shadowOpacity = 0.9
        streak.shadowOffset = .zero
        streak.shadowPath = nil
        layer?.addSublayer(streak)

        CATransaction.begin()
        CATransaction.setCompletionBlock { streak.removeFromSuperlayer() }
        if motion {
            let head = CABasicAnimation(keyPath: "strokeEnd")
            head.fromValue = 0
            head.toValue = 1
            head.duration = duration * 0.6
            head.timingFunction = CAMediaTimingFunction(name: .easeIn)
            let tail = CABasicAnimation(keyPath: "strokeStart")
            tail.fromValue = 0
            tail.toValue = 1
            tail.beginTime = duration * 0.25
            tail.duration = duration * 0.75
            tail.timingFunction = CAMediaTimingFunction(name: .easeOut)
            let group = CAAnimationGroup()
            group.animations = [head, tail]
            group.duration = duration
            group.fillMode = .forwards
            group.isRemovedOnCompletion = false
            streak.add(group, forKey: "fire")
        } else {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            fade.duration = duration
            fade.fillMode = .forwards
            fade.isRemovedOnCompletion = false
            streak.add(fade, forKey: "fire")
        }
        CATransaction.commit()
    }

    private func dist(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    private func control(_ a: CGPoint, _ b: CGPoint, bend: CGFloat) -> CGPoint {
        let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        return CGPoint(x: mid.x - (b.y - a.y) * bend, y: mid.y + (b.x - a.x) * bend)
    }

    static func tintedDot(_ color: NSColor) -> CGImage? {
        let size = 32
        guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let c = color.usingColorSpace(.sRGB) ?? color
        let colors = [NSColor.white.cgColor, c.withAlphaComponent(0.9).cgColor, c.withAlphaComponent(0).cgColor] as CFArray
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.25, 1]) {
            ctx.drawRadialGradient(g, startCenter: CGPoint(x: 16, y: 16), startRadius: 0, endCenter: CGPoint(x: 16, y: 16), endRadius: 16, options: [])
        }
        return ctx.makeImage()
    }

    static let dotImage: CGImage? = {
        let size = 32
        guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let colors = [CGColor(gray: 1, alpha: 1), CGColor(gray: 1, alpha: 0)] as CFArray
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
            ctx.drawRadialGradient(g, startCenter: CGPoint(x: 16, y: 16), startRadius: 0, endCenter: CGPoint(x: 16, y: 16), endRadius: 16, options: [])
        }
        return ctx.makeImage()
    }()
}

/// Deterministic random numbers so the network layout is the same every launch.
struct SeededRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed &* 6364136223846793005 &+ 1442695040888963407 }
    mutating func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 11) / Double(1 << 53)
    }
}

// MARK: - Pulse ring (Core Animation)

/// A ring that radiates or breathes, rendered by Core Animation (no per-frame SwiftUI work).
struct PulseRing: NSViewRepresentable {
    enum Style { case radiate, breathe }
    let color: NSColor
    var style: Style = .radiate
    var cornerRadius: CGFloat? = nil   // nil = circle
    var duration: Double = 1.6
    var lineWidth: CGFloat = 1.3

    func makeNSView(context: Context) -> PulseRingView { PulseRingView() }

    func updateNSView(_ v: PulseRingView, context: Context) {
        v.apply(color: color, style: style, cornerRadius: cornerRadius, duration: duration, lineWidth: lineWidth)
    }
}

final class PulseRingView: NSView {
    private let ring = CAShapeLayer()
    private var key = ""

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer = CALayer()
        ring.fillColor = nil
        layer?.addSublayer(ring)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private var params: (NSColor, PulseRing.Style, CGFloat?, Double, CGFloat)?

    func apply(color: NSColor, style: PulseRing.Style, cornerRadius: CGFloat?, duration: Double, lineWidth: CGFloat) {
        params = (color, style, cornerRadius, duration, lineWidth)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let (color, style, cornerRadius, duration, lineWidth) = params, bounds.width > 0 else { return }
        let newKey = "\(color)\(style)\(String(describing: cornerRadius))\(duration)\(bounds.size)"
        guard newKey != key else { return }
        key = newKey
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.frame = bounds
        let rect = bounds.insetBy(dx: lineWidth, dy: lineWidth)
        ring.path = cornerRadius.map { CGPath(roundedRect: rect, cornerWidth: $0, cornerHeight: $0, transform: nil) } ?? CGPath(ellipseIn: rect, transform: nil)
        ring.strokeColor = color.cgColor
        ring.lineWidth = lineWidth
        ring.shadowColor = color.cgColor
        ring.shadowRadius = 4
        ring.shadowOpacity = 0.9
        ring.shadowOffset = .zero
        ring.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        ring.position = CGPoint(x: bounds.midX, y: bounds.midY)
        ring.removeAllAnimations()
        switch style {
        case .radiate:
            let scale = CABasicAnimation(keyPath: "transform.scale")
            scale.fromValue = 0.38
            scale.toValue = 1
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.9
            fade.toValue = 0
            let g = CAAnimationGroup()
            g.animations = [scale, fade]
            g.duration = duration
            g.repeatCount = .infinity
            g.timingFunction = CAMediaTimingFunction(name: .easeOut)
            ring.add(g, forKey: "pulse")
        case .breathe:
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0.3
            fade.duration = duration
            fade.autoreverses = true
            fade.repeatCount = .infinity
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            ring.add(fade, forKey: "pulse")
        }
        CATransaction.commit()
    }
}

// MARK: - Animated brand mark

/// Two orbits turning around a glowing core (Core Animation).
struct LivingOrbitMark: NSViewRepresentable {
    let accent: NSColor
    let motion: Bool

    func makeNSView(context: Context) -> OrbitMarkView { OrbitMarkView() }
    func updateNSView(_ v: OrbitMarkView, context: Context) { v.apply(accent: accent, motion: motion) }
}

final class OrbitMarkView: NSView {
    private let core = CALayer()
    private let orbits = [CAShapeLayer(), CAShapeLayer()]
    private let satellites = [CALayer(), CALayer()]
    private let holders = [CALayer(), CALayer()]
    private var key = ""

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer = CALayer()
        for i in 0..<2 {
            layer?.addSublayer(holders[i])
            holders[i].addSublayer(orbits[i])
            holders[i].addSublayer(satellites[i])
        }
        layer?.addSublayer(core)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private var accent = NSColor.cyan
    private var motion = true

    func apply(accent: NSColor, motion: Bool) {
        self.accent = accent
        self.motion = motion
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let newKey = "\(accent)\(motion)\(bounds.size)"
        guard bounds.width > 0, newKey != key else { return }
        key = newKey
        let c = CGPoint(x: bounds.midX, y: bounds.midY)
        let r = min(bounds.width, bounds.height) / 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        core.bounds = CGRect(x: 0, y: 0, width: r * 0.45, height: r * 0.45)
        core.position = c
        core.cornerRadius = r * 0.225
        core.backgroundColor = NSColor.white.cgColor
        core.shadowColor = accent.cgColor
        core.shadowRadius = 5
        core.shadowOpacity = 1
        core.shadowOffset = .zero
        let colors = [accent, NSColor(hex: 0x8B6CFF)]
        let tilts: [CGFloat] = [-0.5, 0.6]
        for i in 0..<2 {
            let h = holders[i]
            h.frame = bounds
            h.removeAllAnimations()
            h.setAffineTransform(CGAffineTransform(rotationAngle: tilts[i]))
            let rect = CGRect(x: c.x - r * 0.95, y: c.y - r * 0.42, width: r * 1.9, height: r * 0.84)
            orbits[i].frame = bounds
            orbits[i].path = CGPath(ellipseIn: rect, transform: nil)
            orbits[i].fillColor = nil
            orbits[i].strokeColor = colors[i].withAlphaComponent(0.85).cgColor
            orbits[i].lineWidth = 1.1
            let s = satellites[i]
            s.bounds = CGRect(x: 0, y: 0, width: 4, height: 4)
            s.cornerRadius = 2
            s.backgroundColor = colors[i].cgColor
            s.shadowColor = colors[i].cgColor
            s.shadowRadius = 3
            s.shadowOpacity = 1
            s.shadowOffset = .zero
            s.position = CGPoint(x: rect.maxX, y: rect.midY)
            s.removeAllAnimations()
            if motion {
                let travel = CAKeyframeAnimation(keyPath: "position")
                travel.path = CGPath(ellipseIn: rect, transform: nil)
                travel.duration = i == 0 ? 3.2 : 4.6
                travel.repeatCount = .infinity
                travel.calculationMode = .paced
                s.add(travel, forKey: "orbit")
            }
        }
        core.removeAllAnimations()
        if motion {
            let beat = CABasicAnimation(keyPath: "shadowRadius")
            beat.fromValue = 3
            beat.toValue = 8
            beat.duration = 1.4
            beat.autoreverses = true
            beat.repeatCount = .infinity
            core.add(beat, forKey: "beat")
        }
        CATransaction.commit()
    }
}

// MARK: - SwiftUI motion helpers (one-shot, not per-frame)

/// Fades/slides a block in when a screen appears, with a stagger.
struct Reveal: ViewModifier {
    @Environment(\.motionEnabled) private var motion
    let delay: Double
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown || !motion ? 1 : 0)
            .offset(y: shown || !motion ? 0 : 14)
            .scaleEffect(shown || !motion ? 1 : 0.985, anchor: .top)
            .onAppear {
                guard motion else { return }
                withAnimation(.spring(response: 0.55, dampingFraction: 0.86).delay(delay)) { shown = true }
            }
    }
}

/// Lifts and lights an element under the pointer.
struct HoverLift: ViewModifier {
    @Environment(\.accentColor) private var accent
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(hovering ? 1.02 : 1)
            .shadow(color: accent.opacity(hovering ? 0.35 : 0), radius: hovering ? 12 : 0)
            .animation(.spring(response: 0.3, dampingFraction: 0.75), value: hovering)
            .onHover { hovering = $0 }
    }
}

extension View {
    func reveal(_ delay: Double = 0) -> some View { modifier(Reveal(delay: delay)) }
    func hoverLift() -> some View { modifier(HoverLift()) }
    /// Softly dissolves the bottom edge of a scrolling list instead of cutting rows off. Static mask, no animation cost.
    func scrollFade(_ length: CGFloat = 28) -> some View {
        mask(VStack(spacing: 0) {
            Rectangle().fill(.black)
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: length)
        })
    }
}

/// Blur + scale + fade, for switching screens.
struct BlurFade: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        content
            .blur(radius: active ? 10 : 0)
            .opacity(active ? 0 : 1)
            .scaleEffect(active ? 0.98 : 1)
    }
}

extension AnyTransition {
    static var blurFade: AnyTransition {
        .modifier(active: BlurFade(active: true), identity: BlurFade(active: false))
    }
}
