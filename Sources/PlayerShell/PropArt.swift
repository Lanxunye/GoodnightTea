import SwiftUI
import FeatureProps

struct HandBell: View {
    let tone: BellTone
    let started: Date?
    let deadline: Date?
    let reduceMotion: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: (started == nil && deadline == nil) || reduceMotion)) { tick in
            let t = max(0, tick.date.timeIntervalSince(started ?? tick.date))
            let gain = reduceMotion ? 0 : envelope(t, date: tick.date)
            let phase = t * 6 * Double.pi + (tone == .natural ? sin(t * 7) * 0.55 : 0)
            let angle = sin(phase) * 27 * gain
            ZStack {
                RoundedRectangle(cornerRadius: 26)
                    .fill(LinearGradient(colors: [.orange.opacity(0.17), .pink.opacity(0.06)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                Ellipse().fill(.brown.opacity(0.26)).frame(width: 116, height: 12)
                    .blur(radius: 6).offset(x: -angle * 1.5, y: 88)
                instrument(tongue: -sin(phase - 0.85) * gain * min(1, t * 22) * 48)
                    .rotationEffect(.degrees(angle), anchor: UnitPoint(x: 0.5, y: 0.14))
                if started != nil || deadline != nil {
                    Image(systemName: "wave.3.left").offset(x: -118)
                    Image(systemName: "wave.3.right").offset(x: 118)
                }
            }
        }
        .foregroundStyle(.orange)
        .frame(height: 215)
        .contentShape(Rectangle())
    }

    private func envelope(_ t: Double, date: Date) -> Double {
        if let deadline { return min(1, max(0, deadline.timeIntervalSince(date) / 0.3)) }
        return min(1, max(0, (tone.duration - t) / (tone == .natural ? 0.8 : 1.35)))
    }

    private func instrument(tongue: Double) -> some View {
        let brass = LinearGradient(colors: tone == .silver ? [.gray, .white, .gray, .white, .gray] : [.brown, .orange, .yellow, .white, .yellow, .orange, .brown, .orange],
                                   startPoint: .leading, endPoint: .trailing)
        return ZStack {
            Capsule().fill(LinearGradient(colors: [.black, .brown, .black], startPoint: .leading, endPoint: .trailing))
                .frame(width: 17, height: 96).offset(y: -45)
            Circle().fill(.brown.gradient).stroke(brass, lineWidth: 2)
                .frame(width: 24, height: 24).offset(y: -82)
            ForEach([-69, -16, -11], id: \.self) { y in
                Capsule().fill(brass).frame(width: 21, height: 3).offset(y: CGFloat(y))
            }
            Capsule().fill(brass).frame(width: 31, height: 11).offset(y: -4)
            VStack(spacing: -3) {
                Capsule().fill(.brown).frame(width: 4, height: 51)
                Circle().fill(brass).frame(width: 17, height: 17)
            }
            .rotationEffect(.degrees(tongue), anchor: .top)
            .offset(y: 53)
            Path { p in
                p.move(to: CGPoint(x: 0, y: 82))
                p.addCurve(to: CGPoint(x: 66, y: 0), control1: CGPoint(x: 40, y: 60), control2: CGPoint(x: 9, y: 0))
                p.addCurve(to: CGPoint(x: 132, y: 82), control1: CGPoint(x: 123, y: 0), control2: CGPoint(x: 92, y: 60))
                p.closeSubpath()
            }.fill(brass).frame(width: 132, height: 82).offset(y: 41)
                .scaleEffect(x: 0.81, y: 0.8, anchor: .center)
            Ellipse().fill(.brown.opacity(0.46)).stroke(brass, lineWidth: 4)
                .frame(width: 107, height: 12).offset(y: 65)
            Capsule().fill(.brown.opacity(0.6)).frame(width: 76, height: 2).offset(y: 53)
            Capsule().fill(brass).frame(width: 82, height: 3).offset(y: 56)
        }
        .frame(width: 144, height: 176)
    }
}

struct EmberField: View {
    let time: Double
    let intensity: Double

    var body: some View {
        Canvas { context, size in
            guard intensity > 0 else { return }
            for i in 0..<22 {
                let n = Double(i)
                let progress = (time * (0.055 + Double(i % 4) * 0.018) + n * 0.37).truncatingRemainder(dividingBy: 1)
                let x = (0.5 + 0.44 * sin(n * 13.2)) * size.width + sin(time + n) * 6
                let y = size.height * (1 - progress)
                let radius = 2.0 + Double(i % 6) * 2
                let dot = Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
                let glow = Color.orange.opacity(0.45 * intensity * sin(progress * .pi))
                context.fill(dot, with: .radialGradient(Gradient(colors: [glow, .clear]), center: CGPoint(x: x, y: y), startRadius: 0, endRadius: radius))
            }
        }
    }
}
