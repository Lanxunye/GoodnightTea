import SwiftUI
import FeatureProps

struct BellDurationControl: View {
    @Binding var duration: Int
    @State private var editing = false
    private let presets = [5, 30, 60, 300]

    static func label(_ seconds: Int) -> String {
        [(seconds / 3600, "小时"), (seconds / 60 % 60, "分"), (seconds % 60, "秒")]
            .filter { $0.0 > 0 }.map { "\($0.0)\($0.1)" }.joined()
    }

    var body: some View {
        VStack(spacing: 10) {
            Button { editing = true } label: {
                HStack {
                    Text("持续时长").foregroundStyle(TeaTheme.ink)
                    Spacer()
                    Text("自定义").font(.subheadline)
                    Image(systemName: "chevron.right").font(.caption)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 60))], spacing: 8) {
                ForEach(presets, id: \.self) { seconds in
                    Button { duration = seconds } label: {
                        Text(Self.label(seconds)).font(.subheadline)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(duration == seconds ? Color.white : TeaTheme.red)
                            .background(duration == seconds ? TeaTheme.fill : TeaTheme.red.opacity(0.07), in: Capsule())
                    }.buttonStyle(.plain).accessibilityAddTraits(duration == seconds ? .isSelected : [])
                }
            }
        }
        .sheet(isPresented: $editing) {
            BellTimeEditor(seconds: duration) { duration = $0 }
                .presentationDetents([.medium, .large])
        }
    }
}

struct BellTimeInput {
    var hours: String
    var minutes: String
    var seconds: String

    init(_ total: Int) {
        hours = total < 3600 ? "" : String(total / 3600)
        minutes = total / 60 % 60 == 0 ? "" : String(total / 60 % 60)
        seconds = total % 60 == 0 ? "" : String(total % 60)
    }

    var total: Int? {
        func parse(_ text: String) -> Int? {
            guard text.count <= 2, text.allSatisfy({ $0.isNumber }) else { return nil }
            return text.isEmpty ? 0 : Int(text)
        }
        guard let h = parse(hours), let m = parse(minutes), let s = parse(seconds),
              m < 60, s < 60 else { return nil }
        let result = h * 3600 + m * 60 + s
        return VirtualPropsEngine.bellSeconds.contains(result) ? result : nil
    }
}

private struct BellTimeEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var input: BellTimeInput
    let save: (Int) -> Void

    init(seconds: Int, save: @escaping (Int) -> Void) {
        _input = State(initialValue: BellTimeInput(seconds))
        self.save = save
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        field("时", $input.hours)
                        field("分", $input.minutes)
                        field("秒", $input.seconds)
                    }
                } footer: {
                    Text(input.total.map { "持续摇铃 " + BellDurationControl.label($0) }
                         ?? "请输入 1 秒至 24 小时的时长，分和秒各为 0 至 59。")
                }
            }
            .modifier(TeaSurface())
            .navigationTitle("自定义摇铃时长")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确定") { if let value = input.total { save(value); dismiss() } }
                        .disabled(input.total == nil)
                }
            }
        }
    }

    private func field(_ unit: String, _ text: Binding<String>) -> some View {
        VStack {
            TextField("0", text: text)
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
                .accessibilityLabel(unit)
                .multilineTextAlignment(.center)
                .textFieldStyle(.roundedBorder)
                .font(.title2.monospacedDigit())
            Text(unit).font(.caption).foregroundStyle(.secondary)
        }
    }
}
