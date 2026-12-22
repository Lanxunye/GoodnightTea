import SwiftUI
import TeaAudioCore
import TeaLibrary

public struct PlayerRootView: View {
    @StateObject private var player: ListeningModel
    @State private var tab = 0
    @State private var libraryID = UUID()
    @AppStorage("GoodnightTea.listening.welcome.v1") private var acknowledged = false
    @State private var age = false
    @State private var read = false

    public init() {
        _player = StateObject(wrappedValue: ListeningModel(library: AudioLibrary()))
    }

    public var body: some View {
        Group {
            if acknowledged {
                TabView(selection: $tab) {
                    ListeningHome(model: player)
                        .tabItem { Label("播放", systemImage: "play.circle") }.tag(0)
                    ListeningLibrary(player: player) { id in
                        tab = 0
                        player.playLibraryItem(id)
                    }.id(libraryID).tabItem { Label("资料库", systemImage: "music.note.list") }.tag(1)
                    TeaRoom(player: player) { libraryID = UUID(); tab = 1 }
                        .tabItem { Label("茶间", systemImage: "cup.and.saucer") }.tag(2)
                    DailyHealthView().tabItem { Label("今日", systemImage: "heart.text.square") }.tag(3)
                    NavigationStack {
                        ListeningPrivacy(player: player) {
                            tab = 0
                            age = false
                            read = false
                            acknowledged = false
                        }.navigationTitle("设置")
                    }.tabItem { Label("设置", systemImage: "gearshape") }.tag(4)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        TeaBrandHeader()
                        Text("开始聆听前").font(.title.bold())
                        GroupBox("使用说明") {
                            VStack(alignment: .leading, spacing: 14) {
                                Label("音声保存在本机，播放时可以锁屏或设置定时关闭。", systemImage: "moon.zzz")
                                Label("健康数据与麦克风按需授权，录音仅保存在本机。", systemImage: "hand.raised")
                                Label("音声和节拍用于放松，不提供诊断或治疗。请在适合休息的环境中使用。", systemImage: "headphones")
                            }.font(.subheadline)
                        }
                        Toggle("我已满十八岁", isOn: $age)
                        Toggle("我已阅读使用说明", isOn: $read)
                        Button {
                            acknowledged = true
                            Task { try? await RedactedAuditLogger().record(event: .onboardingCompleted, outcome: .success) }
                        } label: {
                            Text("进入播放器").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
                        }.buttonStyle(.borderedProminent).tint(TeaTheme.fill).buttonBorderShape(.capsule).disabled(!age || !read)
                    }.padding(24).frame(maxWidth: 560)
                }.frame(maxWidth: .infinity).background(TeaTheme.background)
            }
        }
        .tint(TeaTheme.red).groupBoxStyle(TeaCardStyle()).modifier(TeaAppearanceModifier())
    }
}

private struct ListeningLibrary: View {
    @ObservedObject var player: ListeningModel
    let onPlay: (UUID) -> Void
    @StateObject private var model: AudioLibraryViewModel
    @State private var importing = false
    @State private var repairing: AudioLibraryItem?
    @State private var editing: AudioLibraryItem?
    @State private var deleting: AudioLibraryItem?

    init(player: ListeningModel, onPlay: @escaping (UUID) -> Void) {
        self.player = player
        self.onPlay = onPlay
        _model = StateObject(wrappedValue: AudioLibraryViewModel(library: player.library))
    }

    var body: some View {
        NavigationStack {
            List {
                if player.importing || model.isWorking { ProgressView("正在更新资料库…") }
                if let message = model.message ?? player.message {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
                if model.items.isEmpty && !player.importing && !model.isWorking {
                    ContentUnavailableView {
                        Label(model.searchText.isEmpty && !model.favoritesOnly && !model.missingOnly ? "点右上角加号导入音声" : "未找到音声", systemImage: "music.note.list")
                    } actions: {
                        if !model.searchText.isEmpty || model.favoritesOnly || model.missingOnly {
                            Button("清除筛选") { model.searchText = ""; model.favoritesOnly = false; model.missingOnly = false }
                        }
                    }
                }
                ForEach(model.items) { item in
                    HStack {
                        Button {
                            if item.fileState == .missing { repairing = item; importing = true }
                            else { onPlay(item.id) }
                        } label: {
                            HStack(spacing: 14) {
                                LibraryCover(item: item, library: player.library, fallback: item.fileState == .missing ? "exclamationmark.triangle" :
                                        (item.id == player.queue.current?.id && player.playing ? "waveform" : "play.fill"))

                                VStack(alignment: .leading, spacing: 6) {
                                    Text(item.asset.metadata.title).foregroundStyle(TeaTheme.ink).lineLimit(2)
                                    Text(item.fileState == .missing ? "文件缺失，点此修复" :
                                            [item.asset.metadata.artist, teaTime(item.asset.metadata.duration.rawValue)]
                                            .compactMap { $0 }.joined(separator: " · "))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if item.isFavorite { Image(systemName: "heart.fill").foregroundStyle(TeaTheme.red) }
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Menu {
                            Button("编辑封面与资料", systemImage: "pencil") { editing = item }
                            if item.fileState == .available {
                                ShareLink(item: item.asset.location) { Label("分享音频", systemImage: "square.and.arrow.up") }
                            }
                            Button("删除音声", systemImage: "trash", role: .destructive) { deleting = item }
                        } label: { Image(systemName: "ellipsis").frame(width: 36, height: 44) }
                            .accessibilityLabel("管理音声")
                    }.padding(.vertical, 4)
                }
            }
            .navigationTitle("资料库").modifier(TeaSurface())
            .searchable(text: $model.searchText, prompt: "名称、作者或标签")
            .onChange(of: model.searchText) { _, _ in model.reload() }
            .onAppear { model.reload() }
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Menu {
                        Toggle("仅收藏", isOn: $model.favoritesOnly)
                        Toggle("仅缺失", isOn: $model.missingOnly)
                        Picker("资料库排序", selection: $model.sort) {
                            Text("导入时间").tag(AudioLibrarySort.importedAt)
                            Text("名称").tag(AudioLibrarySort.title)
                            Text("时长").tag(AudioLibrarySort.duration)
                            Text("文件大小").tag(AudioLibrarySort.fileSize)
                        }
                        Toggle("升序", isOn: $model.ascending)
                    } label: { Label("筛选与排序", systemImage: "line.3.horizontal.decrease.circle") }
                    Button("导入", systemImage: "plus") { repairing = nil; importing = true }
                        .disabled(player.importing || model.isWorking)
                }
            }
            .onChange(of: model.favoritesOnly) { _, _ in model.reload() }
            .onChange(of: model.missingOnly) { _, _ in model.reload() }
            .onChange(of: model.sort) { _, _ in model.reload() }
            .onChange(of: model.ascending) { _, _ in model.reload() }
            .modifier(AudioImport(presented: $importing, multiple: repairing == nil) { urls in
                if let repairing, let url = urls.first { model.repair(repairing, using: url) }
                else { Task { await player.importFiles(urls); model.reload() } }
                repairing = nil
            })
            .sheet(item: $editing) { AudioLibraryEditView(item: $0, model: model) }
            .alert("删除这条音声？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                   presenting: deleting) { item in
                Button("取消", role: .cancel) {}
                Button("删除", role: .destructive) {
                    Task {
                        do { try await player.remove(item.id); model.reload() }
                        catch { model.message = "删除未完成，请重试。" }
                    }
                }
            } message: { item in Text("将删除「\(item.asset.metadata.title)」的本机副本、资料记录、封面。外部来源文件会保留。") }
        }
    }
}

private extension ListeningModel {
    func remove(_ id: UUID) async throws {
        if queue.current?.id == id { await releasePlayback() }
        try await library.deleteItem(id: id)
        await reload()
    }
}

private struct ListeningPrivacy: View {
    @ObservedObject var player: ListeningModel
    let reset: () -> Void
    @State private var granted = false
    @State private var available = false
    @State private var erase = false
    @State private var working = false
    @State private var message: String?
    private let provider: any HealthDataProviding = {
        #if os(iOS) && canImport(HealthKit)
        HealthKitDailyDataProvider()
        #else
        UnavailableHealthDataProvider()
        #endif
    }()

    var body: some View {
        List {
            TeaAppearanceSettings()
            Section("健康数据") {
                Text("在本机对照此前七天的睡眠、步数、锻炼和活动量，建议音声风格。心率变异性仅供查看。你可随时在系统设置中管理读取权限。")
                if !granted { Button("请求读取权限") {
                    Task {
                        do {
                            try await provider.requestReadAuthorization()
                            granted = await listeningConsents.isGranted(.healthDataUse)
                            message = "已完成权限请求，可在「今日」查看可用数据。"
                        } catch { message = "无法获取权限，请检查系统设置。" }
                    }
                }.disabled(!available) } else {
                    Button("停止读取健康数据") {
                        Task {
                            await listeningConsents.revoke(.healthDataUse)
                            granted = false
                            message = "已停止读取健康数据。"
                        }
                    }
                }
            }
            Section("本地数据") {
                Text("可以在资料库单独删除音声、录音和封面。")
                Button("重新显示使用说明") { Task { await player.releasePlayback(); reset() } }
                Button("清除全部本地数据", role: .destructive) { erase = true }
            }
            if let message { Text(message).font(.footnote) }
        }
        .modifier(TeaSurface()).disabled(working || player.importing)
        .task {
            available = await provider.isHealthDataAvailable()
            granted = await listeningConsents.isGranted(.healthDataUse)
        }
        .alert("清除晚安茶全部本地数据？", isPresented: $erase) {
            Button("取消", role: .cancel) {}
            Button("永久清除", role: .destructive) {
                working = true
                Task {
                    defer { working = false }
                    do {
                        await player.releasePlayback()
                        try await player.library.eraseAllManagedData()
                        await listeningConsents.resetFirstUse()
                        _ = try await LocalDataEraser.live().eraseAll()
                        player.resetPreferences()
                        reset()
                    } catch { message = "清除未完成，请重试。" }
                }
            }
        } message: { Text("包括音声、录音、封面、旧版本资料、偏好、审计记录和本机凭据。此操作无法撤销。") }
    }
}

private struct LibraryCover: View {
    let item: AudioLibraryItem
    let library: AudioLibrary
    let fallback: String
    @State private var url: URL?
    var body: some View {
        ZStack {
            TeaTheme.red.opacity(0.07)
            Image(systemName: fallback).foregroundStyle(TeaTheme.red)
            if let url { LocalCover(url: url, size: 160) }
        }
        .frame(width: 50, height: 50).clipShape(RoundedRectangle(cornerRadius: 12))
        .task(id: item.artworkFileName) {
            url = nil
            guard item.artworkFileName != nil else { return }
            let next = try? await library.artworkURL(id: item.id)
            if !Task.isCancelled { url = next }
        }
    }
}
