import SwiftUI

/// One timer per effect. Extending a deadline never reschedules the audio buffer.
@MainActor final class StudioEffectTimer: ObservableObject {
    static let validSeconds = 1...86_400
    @Published private(set) var active = false
    @Published private(set) var deadline: ContinuousClock.Instant?
    private var expiry: Task<Void, Never>?
    private let setLoop: (Bool) -> Void

    init(setLoop: @escaping (Bool) -> Void) { self.setLoop = setLoop }

    func toggle() {
        if active { stop() }
        else { active = true; setLoop(true) }
    }

    func add(seconds: Int) {
        guard Self.validSeconds.contains(seconds) else { return }
        let now = ContinuousClock.now
        let end = max(now, deadline ?? now) + .seconds(seconds)
        expiry?.cancel()
        deadline = end
        if !active { toggle() }
        expiry = Task { [weak self] in
            do { try await Task.sleep(until: end, clock: .continuous) }
            catch { return }
            guard !Task.isCancelled, self?.deadline == end else { return }
            self?.stop()
        }
    }

    func stop() {
        expiry?.cancel()
        expiry = nil
        deadline = nil
        guard active else { return }
        active = false
        setLoop(false)
    }
}

struct StudioEffectControls: View {
    let name: String
    @ObservedObject var timer: StudioEffectTimer
    @Binding var seconds: Int
    let recording: Bool
    let hit: () -> Void
    @State private var editing = false
    @State private var input = ""

    private var value: Int? {
        guard let n = Int(input), StudioEffectTimer.validSeconds.contains(n) else { return nil }
        return n
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Menu {
                    ForEach([1, 3, 5, 10, 15, 30, 60], id: \.self) { preset in
                        Button("\(preset) 秒") { seconds = preset }
                    }
                    Button("自定义秒数…") { input = String(seconds); editing = true }
                } label: {
                    Label("每次 \(seconds) 秒", systemImage: "timer")
                    Image(systemName: "chevron.down").font(.caption2)
                }.accessibilityLabel("\(name)每次添加 \(seconds) 秒")
                Spacer()
                if let end = timer.deadline {
                    TimelineView(.periodic(from: .now, by: 0.2)) { _ in
                        let remaining = max(.zero, ContinuousClock.now.duration(to: end)).components
                        let count = remaining.seconds + (remaining.attoseconds > 0 ? 1 : 0)
                        Text("剩余 " + teaTime(count * 1000)).monospacedDigit()
                    }
                } else if timer.active {
                    Text("连续播放中")
                }
            }.font(.subheadline).foregroundStyle(TeaTheme.red)
            HStack(spacing: 8) {
                Button(action: hit) {
                    Text("单次").frame(maxWidth: .infinity, minHeight: 34)
                }.disabled(timer.active).buttonStyle(.bordered).accessibilityLabel(name + "单次")
                Button { timer.add(seconds: seconds) } label: {
                    Text("+\(seconds) 秒").monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: 34)
                }.buttonStyle(.bordered).accessibilityLabel("\(name)添加 \(seconds) 秒")
                Button { timer.toggle() } label: {
                    Text(timer.active ? "停止" : "连续").frame(maxWidth: .infinity, minHeight: 34)
                }.buttonStyle(.borderedProminent).tint(timer.active ? TeaTheme.fill : Color(white: 0.24))
                    .accessibilityLabel((timer.active ? "停止" : "连续") + name)
            }.disabled(!recording)
        }
        .alert("\(name)每次添加的秒数", isPresented: $editing) {
            TextField("秒数", text: $input)
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
            Button("取消", role: .cancel) {}
            Button("确定") { if let value { seconds = value } }.disabled(value == nil)
        } message: { Text("输入 1 至 86400 的整数。修改后，下次点按生效。") }
    }
}
