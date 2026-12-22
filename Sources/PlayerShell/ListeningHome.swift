import SwiftUI
import UniformTypeIdentifiers
import TeaLibrary
import TeaAudioCore

func teaTime(_ ms: Int64) -> String {
    let seconds = max(0, ms / 1000)
    return seconds >= 3600
        ? String(format: "%lld:%02lld:%02lld", seconds / 3600, seconds / 60 % 60, seconds % 60)
        : String(format: "%02lld:%02lld", seconds / 60, seconds % 60)
}

struct AudioImport: ViewModifier {
    @Binding var presented: Bool
    let multiple: Bool
    let picked: ([URL]) -> Void
    func body(content: Content) -> some View {
        #if os(iOS)
        content.sheet(isPresented: $presented) {
            AudioDocumentPicker(contentTypes: [.audio], allowsMultipleSelection: multiple, onPick: {
                presented = false
                picked($0)
            }, onCancel: { presented = false })
        }
        #else
        content.fileImporter(isPresented: $presented, allowedContentTypes: [.audio],
                             allowsMultipleSelection: multiple) { result in
            if let urls = try? result.get() { picked(urls) }
        }
        #endif
    }
}

package struct ListeningHome: View {
    @ObservedObject private var model: ListeningModel
    @State private var importing = false
    @State private var showingList = false
    @State private var dragging: Double?
    @State private var artwork: URL?
    @State private var customTimer = false
    @State private var minutes = 45
    package init(model: ListeningModel) { self.model = model }

    package var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        HStack {
                            Image(systemName: "cup.and.saucer.fill").foregroundStyle(TeaTheme.red)
                            Text("晚安茶").font(.title2.bold())
                            Spacer()
                            if model.importing { ProgressView() }
                            if model.queue.current != nil { Button { importing = true } label: {
                                Image(systemName: "plus").font(.title3.weight(.medium))
                                    .frame(width: 42, height: 42).background(TeaTheme.card, in: Circle())
                            }.accessibilityLabel("导入音声").disabled(model.importing) }
                        }
                        Spacer(minLength: 22)
                        ListeningCover(url: artwork)
                            .frame(width: min(334, max(168, proxy.size.height * 0.39), proxy.size.width * 0.73))
                            .padding(.bottom, 30)
                        if let item = model.queue.current {
                            playingInfo(item)
                            transport
                            options
                        } else if model.loading { ProgressView() }
                        else {
                            Text("今晚想听什么？").font(.title2.bold())
                            Text("从文件导入，或在茶间录制自己的助眠声轨。")
                                .font(.subheadline).foregroundStyle(.secondary).padding(.top, 8)
                            Button { importing = true } label: {
                                Label(model.importing ? "正在导入…" : "导入音声", systemImage: "folder.badge.plus")
                                    .font(.headline).padding(.horizontal, 28).padding(.vertical, 8)
                            }.buttonStyle(.borderedProminent).tint(TeaTheme.fill).buttonBorderShape(.capsule)
                                .disabled(model.importing).padding(.top, 26)
                        }
                        Spacer(minLength: 22)
                        if let message = model.message {
                            HStack {
                                Text(message).font(.footnote)
                                Spacer()
                                Button("知道了") { model.message = nil }
                            }.padding().background(TeaTheme.card, in: RoundedRectangle(cornerRadius: 16))
                        }
                    }
                    .frame(maxWidth: 510, minHeight: max(0, proxy.size.height - 30))
                    .padding(.horizontal, 26).padding(.vertical, 14)
                    .frame(maxWidth: .infinity)
                }
            }
            .background(TeaTheme.background)
            .foregroundStyle(TeaTheme.ink)
            .task { await model.reload() }
            .task(id: model.queue.current?.artworkFileName) {
                artwork = nil
                if let item = model.queue.current, item.artworkFileName != nil {
                    let value = try? await model.library.artworkURL(id: item.id)
                    if !Task.isCancelled { artwork = value }
                }
            }
            .onChange(of: model.queue.current?.id) { _, _ in dragging = nil }
            .modifier(AudioImport(presented: $importing, multiple: true) { urls in
                Task { await model.importFiles(urls) }
            })
            .sheet(isPresented: $showingList) { PlaylistView(model: model) }
            .sheet(isPresented: $customTimer) {
                VStack(spacing: 24) {
                    Text("定时关闭").font(.headline)
                    Stepper("\(minutes) 分钟", value: $minutes, in: 1...240)
                    Button("开始计时") { model.setTimer(minutes: minutes); customTimer = false }
                        .buttonStyle(.borderedProminent).tint(TeaTheme.fill)
                }.padding(28).presentationDetents([.height(235)]).presentationDragIndicator(.visible)
            }
        }
    }

    private func playingInfo(_ item: AudioLibraryItem) -> some View {
        VStack(spacing: 7) {
            Text(item.asset.metadata.title).font(.title2.bold()).multilineTextAlignment(.center)
                .lineLimit(2).minimumScaleFactor(0.82)
            Text(item.asset.metadata.artist.flatMap { $0.isEmpty ? nil : $0 } ?? "本地音声")
                .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            let maxTime = Double(max(1, model.duration))
            let time = min(maxTime, dragging ?? Double(model.position))
            Slider(value: Binding(get: { time }, set: { dragging = $0 }), in: 0...maxTime) { editing in
                if !editing, let dragging { model.seek(dragging); self.dragging = nil }
            }.accessibilityLabel("播放进度").accessibilityValue(teaTime(Int64(time))).padding(.top, 12)
            HStack {
                Text(teaTime(Int64(time)))
                Spacer()
                Text(teaTime(model.duration))
            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
    }

    private var transport: some View {
        HStack(spacing: 0) {
            jump(-15)
            Spacer()
            Button { model.skip(previous: true) } label: { Image(systemName: "backward.end.fill").frame(width: 44, height: 48) }
                .accessibilityLabel("上一首")
            Spacer()
            Button { model.toggle() } label: {
                Image(systemName: model.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 29, weight: .semibold)).foregroundStyle(.white)
                    .offset(x: model.playing ? 0 : 2).frame(width: 76, height: 76)
                    .background(TeaTheme.fill, in: Circle()).shadow(color: TeaTheme.red.opacity(0.2), radius: 10, y: 6)
            }.accessibilityLabel(model.playing ? "暂停" : "播放")
            Spacer()
            Button { model.skip(previous: false) } label: { Image(systemName: "forward.end.fill").frame(width: 44, height: 48) }
                .accessibilityLabel("下一首")
            Spacer()
            jump(15)
        }.font(.title2).buttonStyle(.plain).padding(.vertical, 20)
    }
    private func jump(_ seconds: Int64) -> some View {
        Button { model.seek(Double(model.position + seconds * 1_000)) } label: {
            Image(systemName: seconds < 0 ? "gobackward.15" : "goforward.15")
                .font(.title3).foregroundStyle(.secondary).frame(width: 40, height: 48)
        }.accessibilityLabel(seconds < 0 ? "后退十五秒" : "前进十五秒")
    }

    private var options: some View {
        HStack(spacing: 0) {
            Menu {
                Picker("播放方式", selection: Binding(get: { model.queue.mode }, set: model.setMode)) {
                    ForEach(ListeningMode.allCases, id: \.self) { mode in
                        Label(mode.rawValue, systemImage: mode.icon).tag(mode)
                    }
                }
            } label: { option(model.queue.mode.icon, model.queue.mode.rawValue) }
            Menu {
                Picker("播放速度", selection: Binding(get: { model.rate }, set: model.setRate)) {
                    ForEach([0.5, 0.75, 0.9, 1, 1.1, 1.25, 1.5, 2], id: \.self) { value in
                        Text(value.formatted() + "×").tag(value)
                    }
                }
            } label: { option("speedometer", model.rate.formatted() + "×") }
            Menu {
                Button("关闭定时") { model.cancelTimer() }
                Button("本首播完停止") { model.setTimer(minutes: -1) }
                ForEach([10, 20, 30, 45, 60, 90], id: \.self) { value in
                    Button("\(value) 分钟") { model.setTimer(minutes: value) }
                }
                Button("自定义…") { customTimer = true }
            } label: {
                if let deadline = model.deadline {
                    VStack(spacing: 6) {
                        Image(systemName: "moon.zzz.fill").font(.title3)
                        Text(deadline, style: .timer).font(.caption2.monospacedDigit()).multilineTextAlignment(.center)
                    }.frame(maxWidth: .infinity).foregroundStyle(TeaTheme.red)
                } else { option("moon.zzz", model.stopAtEnd ? "本首结束" : "定时关闭") }
            }
            Button { showingList = true } label: {
                option("list.bullet", "\((model.queue.index ?? 0) + 1) / \(model.queue.tracks.count)")
            }.accessibilityLabel("播放列表，共 \(model.queue.tracks.count) 首")
        }.buttonStyle(.plain).menuStyle(.borderlessButton)
            .padding(.vertical, 14).background(TeaTheme.card.opacity(0.82), in: RoundedRectangle(cornerRadius: 22))
    }
    private func option(_ symbol: String, _ title: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.title3)
            Text(title).font(.caption2).lineLimit(1).minimumScaleFactor(0.75)
        }.frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
    }
}

private struct ListeningCover: View {
    let url: URL?
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 32, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.62, green: 0.21, blue: 0.22),
                                              Color(red: 0.33, green: 0.075, blue: 0.11)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            GeometryReader { proxy in
                let side = proxy.size.width
                ZStack {
                    ForEach(0..<12, id: \.self) { i in
                        Circle().stroke(.white.opacity(0.12), lineWidth: 0.8)
                            .frame(width: side * (0.58 + Double(i) * 0.062))
                    }
                    Circle().fill(.white.opacity(0.10)).frame(width: side * 0.51)
                    Image(systemName: "cup.and.saucer.fill").font(.system(size: side * 0.22, weight: .light))
                        .foregroundStyle(.white.opacity(0.94))
                }.frame(width: side, height: side)
            }
            if let url {
                LocalCover(url: url, size: 1100)
            }
        }.aspectRatio(1, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
            .shadow(color: TeaTheme.red.opacity(0.20), radius: 16, y: 10).accessibilityHidden(true)
    }
}

private struct PlaylistView: View {
    @ObservedObject var model: ListeningModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(model.queue.tracks) { item in
                        let current = model.queue.current?.id == item.id
                        Button {
                            model.playLibraryItem(item.id)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: current ? "waveform" : "music.note")
                                    .foregroundStyle(current ? TeaTheme.red : .secondary).frame(width: 22)
                                Text(item.asset.metadata.title).lineLimit(2)
                                    .foregroundStyle(current ? TeaTheme.red : TeaTheme.ink)
                                Spacer()
                                Text(teaTime(item.asset.metadata.duration.rawValue))
                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }.padding(.vertical, 5)
                        }
                    }.onMove(perform: model.move)
                } header: {
                    Text("\(model.queue.tracks.count) 首 · \(model.queue.order.rawValue)")
                }
            }
            .modifier(TeaSurface()).navigationTitle("播放列表")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                ToolbarItemGroup(placement: .primaryAction) {
                    Menu {
                        Picker("列表排序", selection: Binding(get: { model.queue.order }, set: model.setOrder)) {
                            ForEach(TrackOrder.allCases, id: \.self) { order in Text(order.rawValue).tag(order) }
                        }
                    } label: { Label("列表排序", systemImage: "arrow.up.arrow.down") }
                    #if os(iOS)
                    EditButton()
                    #endif
                }
            }
        }.presentationDragIndicator(.visible)
    }
}
