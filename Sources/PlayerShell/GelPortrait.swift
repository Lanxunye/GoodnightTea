import SwiftUI
import FeatureProps

struct GooInteractionSurface: View {
    let triggered: Bool
    let reduceMotion: Bool
    let onInteraction: (SlimeInteractionPhase, Double) -> Void
    @State private var drag = CGSize.zero
    @State private var contact: CGFloat = 0
    @State private var held = false
    @State private var feedbackTime = Date.distantPast
    @State private var feedbackPoint = CGSize.zero
    @GestureState private var touching = false

    var body: some View {
        GeometryReader { proxy in
            TimelineView(.animation(minimumInterval: 1 / 45, paused: reduceMotion)) { tick in
                let phase = reduceMotion ? 0 : tick.date.timeIntervalSinceReferenceDate
                GelPortrait(time: phase, drag: drag, contact: contact,
                            pressure: held || triggered ? 1 : 0)
                    .animation(reduceMotion ? nil : .interactiveSpring(response: held ? 0.12 : 0.52,
                                                                     dampingFraction: held ? 0.86 : 0.48), value: drag)
                    .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.58), value: held)
                    .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.62), value: triggered)
            }
            .background(LinearGradient(colors: [Color(red: 0.87, green: 0.98, blue: 0.97),
                                                Color(red: 0.74, green: 0.9, blue: 0.88),
                                                Color(red: 0.92, green: 0.95, blue: 0.81)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing))
            .clipShape(RoundedRectangle(cornerRadius: 28))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($touching) { _, state, _ in state = true }
                .onChanged { value in
                    let width = proxy.size.width
                    let p = value.translation
                    let limit = width * 0.31
                    drag = CGSize(width: min(limit, max(-limit, p.width)), height: min(52, max(-94, p.height)))
                    let velocity = hypot(value.velocity.width, value.velocity.height)
                    let strength = min(1, 0.2 + velocity / 1100 + hypot(drag.width, drag.height) / 260)
                    let now = Date()
                    if !held {
                        contact = min(1, max(-1, (value.startLocation.x - width / 2) / max(1, limit)))
                        held = true
                        onInteraction(.press, strength)
                    } else {
                        let elapsed = now.timeIntervalSince(feedbackTime)
                        let travel = hypot(p.width - feedbackPoint.width, p.height - feedbackPoint.height)
                        guard elapsed > 0.16 && (travel > 7 || elapsed > 0.32) else { return }
                        onInteraction(.drag, strength)
                    }
                    feedbackPoint = p
                    feedbackTime = now
                }
                .onEnded { _ in release() })
            .onChange(of: touching) { _, down in if !down { release() } }
            .onDisappear { release() }
        }
    }

    private func release() {
        guard held else { return }
        held = false
        let strength = min(1, 0.25 + hypot(drag.width, drag.height) / 110)
        drag = .zero
        onInteraction(.release, strength)
    }
}

// The base stays planted. Higher layers shear with the finger, thinning as the gel stretches.
nonisolated private struct GelPortrait: View, Animatable {
    let time: Double
    var drag: CGSize
    var contact: CGFloat
    var pressure: CGFloat

    var animatableData: AnimatablePair<CGSize.AnimatableData, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(drag.animatableData, .init(contact, pressure)) }
        set {
            drag.animatableData = newValue.first
            contact = newValue.second.first
            pressure = newValue.second.second
        }
    }

    var body: some View {
        Canvas { context, size in
            let mid = size.width / 2, floor = size.height * 0.8
            let spread = min(115, size.width * 0.32)
            let pull = min(1, hypot(drag.width, drag.height) / 100)
            let squash = pressure * (1 - pull * 0.88)
            let height = 124 - 28 * squash - drag.height * 0.67 + 3 * sin(time * 1.9)
            let lean = drag.width * 0.79 + contact * 13 * pressure
            func point(_ u: CGFloat, _ v: CGFloat) -> CGPoint {
                let shear = lean * v * v
                let width = spread * (1 + squash * 0.13 - pull * v * 0.41)
                let wobble = sin(time * 2.1 + u * 3 + v * 2) * 3 * v
                let dent = 21 * squash * exp(-pow((u - contact * 0.52) * 3, 2))
                return CGPoint(x: mid + shear + u * width + wobble,
                               y: floor - v * height + dent * v * v + 3 * sin(time * 2.4 + u * 4) * v)
            }
            var outline = Path()
            outline.move(to: point(0, 0))
            outline.addCurve(to: point(-1, 0.29), control1: point(-0.72, -0.02), control2: point(-1.09, 0.05))
            outline.addCurve(to: point(-0.5, 0.9), control1: point(-0.98, 0.56), control2: point(-0.75, 0.79))
            outline.addCurve(to: point(0, 1), control1: point(-0.35, 1.02), control2: point(-0.16, 1.02))
            outline.addCurve(to: point(0.56, 0.86), control1: point(0.19, 1.03), control2: point(0.37, 1.02))
            outline.addCurve(to: point(1, 0.27), control1: point(0.79, 0.69), control2: point(1.05, 0.53))
            outline.addCurve(to: point(0, 0), control1: point(0.99, 0.03), control2: point(0.58, -0.02))
            outline.closeSubpath()
            let jade = Color(red: 0.01, green: 0.32, blue: 0.29)
            let lime = Color(red: 0.73, green: 1, blue: 0.58)
            let mint = Color(red: 0.22, green: 0.89, blue: 0.67)
            context.drawLayer { shadow in
                shadow.addFilter(.blur(radius: 9))
                let foot = CGRect(x: mid - spread, y: floor - 14, width: spread * 2, height: 26)
                shadow.fill(Path(ellipseIn: foot), with: .color(jade.opacity(0.44)))
            }
            context.fill(outline, with: .linearGradient(Gradient(colors: [.white, mint, .teal, jade, mint]),
                startPoint: point(-0.21, 1.06), endPoint: point(0.12, -0.05)))
            context.drawLayer { gel in
                gel.clip(to: outline)
                gel.fill(outline, with: .radialGradient(Gradient(colors: [lime.opacity(0.94), mint.opacity(0.5), .clear]),
                    center: point(-0.33, 0.24), startRadius: 0, endRadius: spread))
                for i in 0..<32 {
                    let n = Double(i)
                    let u = sin(n * 17.1) * 0.84 + cos(time + n) * 0.024
                    let v = 0.14 + 0.66 * abs(sin(n * 7.4)) + sin(time * 1.6 + n) * 0.03
                    bubble(&gel, at: point(u, v), radius: 1.4 + 4.5 * pow(cos(n * 3.7), 6))
                }
                var shine = Path()
                shine.move(to: point(-0.78, 0.55))
                shine.addQuadCurve(to: point(-0.12, 0.93), control: point(-0.55, 0.96))
                shine.addQuadCurve(to: point(-0.78, 0.55), control: point(-0.36, 0.76))
                gel.fill(shine, with: .color(.white.opacity(0.8)))
                var rim = Path()
                rim.move(to: point(-0.77, 0.13))
                rim.addQuadCurve(to: point(0.94, 0.32), control: point(0.53, -0.1))
                gel.stroke(rim, with: .linearGradient(Gradient(colors: [.clear, lime, .clear]),
                    startPoint: point(-0.8, 0), endPoint: point(0.95, 0)), lineWidth: 5)
                if pressure > 0 {
                    gel.fill(outline, with: .radialGradient(Gradient(colors: [jade.opacity(0.5 * pressure), .clear]),
                        center: point(contact * 0.5, 0.75), startRadius: 2, endRadius: 33))
                }
            }
            context.stroke(outline, with: .color(.white.opacity(0.5)), lineWidth: 1.5)
            for side in [-1.0, 1.0] {
                let p = CGPoint(x: mid + side * (spread * 1.17 + 6 * sin(time + side)), y: floor - 8 + side * 10)
                bubble(&context, at: p, radius: side > 0 ? 11 : 7)
            }
        }
    }

    private func bubble(_ c: inout GraphicsContext, at p: CGPoint, radius r: CGFloat) {
        let circle = Path(ellipseIn: CGRect(x: p.x-r, y: p.y-r, width: 2*r, height: 2*r))
        c.fill(circle, with: .linearGradient(Gradient(colors: [.teal.opacity(0.58), .mint.opacity(0.25), .white.opacity(0.85)]),
                                             startPoint: CGPoint(x: p.x, y: p.y-r), endPoint: CGPoint(x: p.x, y: p.y+r)))
        c.stroke(circle, with: .color(.white.opacity(0.42)), lineWidth: 0.7)
        let glint = CGRect(x: p.x-r*0.61, y: p.y-r*0.64, width: r*0.6, height: r*0.48)
        c.fill(Path(ellipseIn: glint), with: .color(.white))
    }
}
