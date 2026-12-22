#if canImport(SwiftUI)
import TeaAudioCore
import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#endif

@MainActor
public final class AudioLibraryViewModel: ObservableObject {
    @Published public private(set) var items: [AudioLibraryItem] = []
    @Published public var searchText = ""
    @Published public var favoritesOnly = false
    @Published public var missingOnly = false
    @Published public var sort: AudioLibrarySort = .importedAt
    @Published public var ascending = false
    @Published public private(set) var isWorking = false
    @Published public var message: String?

    public let library: AudioLibrary

    public init(library: AudioLibrary = AudioLibrary()) { self.library = library }

    public func reload() {
        Task {
            do {
                let filter: AudioLibraryFilter = missingOnly ? .missing : (favoritesOnly ? .favorites : .all)
                items = try await library.items(search: searchText, filter: filter,
                                                sort: sort, ascending: ascending)
                message = nil
            } catch { message = Self.message(for: error) }
        }
    }

    public func importFiles(_ urls: [URL]) {
        isWorking = true
        Task {
            var imported = 0, duplicates = 0
            for url in urls {
                do {
                    switch try await library.importFile(at: url) {
                    case .imported: imported += 1
                    case .duplicate: duplicates += 1
                    }
                } catch { message = Self.message(for: error) }
            }
            isWorking = false; reload()
            if message == nil { message = "已导入 \(imported) 个，跳过 \(duplicates) 个重复文件。" }
        }
    }

    public func save(_ item: AudioLibraryItem, edits: AudioLibraryEdits) {
        Task {
            do { _ = try await library.edit(id: item.id, edits: edits); reload() }
            catch { message = Self.message(for: error) }
        }
    }

    public func setArtwork(for item: AudioLibraryItem, source: URL?) {
        Task {
            do { _ = try await library.setArtwork(id: item.id, source: source); reload() }
            catch { message = Self.message(for: error) }
        }
    }

    public func deleteItem(
        _ item: AudioLibraryItem,
        relatedCleanup: @escaping @Sendable (UUID) async throws -> Void
    ) async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await relatedCleanup(item.id)
            try await library.deleteItem(id: item.id)
            reload()
            message = "音频副本、资料库记录和增强派生内容已一并删除。"
        } catch { message = Self.message(for: error); reload() }
    }

    public func repair(_ item: AudioLibraryItem, using url: URL) {
        Task {
            do { _ = try await library.repairMissingFile(id: item.id, using: url); reload() }
            catch { message = Self.message(for: error) }
        }
    }

    public func importerFailed(_ error: Error) {
        let value = error as NSError
        guard !(value.domain == NSCocoaErrorDomain && value.code == NSUserCancelledError) else { return }
        message = "无法打开系统文件选择器，请重试。"
    }

    private static func message(for error: Error) -> String {
        guard let error = error as? AudioLibraryError else { return "资料库操作失败，请稍后重试。" }
        switch error {
        case .unsupportedFormat: return "不支持这种文件格式。"
        case .permissionExpired: return "文件访问权限已失效，请重新选择文件。"
        case let .insufficientSpace(required, available):
            return "本机空间不足（需要 \(required) 字节，可用 \(available) 字节）。"
        case .invalidAudio: return "文件不是可读取的音频或音频元数据损坏。"
        case .duplicate: return "该音频已经存在。"
        case .notFound: return "资料库记录不存在。"
        case .repairContentMismatch: return "所选文件与缺失音频内容不一致。"
        case .persistenceCorrupted: return "资料库索引损坏，需要恢复备份。"
        case .ioFailure: return "本机文件操作失败。"
        }
    }
}

#if os(iOS)
@MainActor
public enum AudioDocumentPickerFactory {
    public static func make(allowsMultipleSelection: Bool) -> UIDocumentPickerViewController {
        make(contentTypes: [.audio], allowsMultipleSelection: allowsMultipleSelection)
    }

    public static func make(contentTypes: [UTType],
                            allowsMultipleSelection: Bool) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: true)
        picker.allowsMultipleSelection = allowsMultipleSelection
        picker.shouldShowFileExtensions = true
        return picker
    }
}

public struct AudioDocumentPicker: UIViewControllerRepresentable {
    let contentTypes: [UTType]
    let allowsMultipleSelection: Bool
    let onPick: ([URL]) -> Void
    let onCancel: () -> Void

    public init(contentTypes: [UTType], allowsMultipleSelection: Bool,
                onPick: @escaping ([URL]) -> Void, onCancel: @escaping () -> Void) {
        self.contentTypes = contentTypes
        self.allowsMultipleSelection = allowsMultipleSelection
        self.onPick = onPick
        self.onCancel = onCancel
    }

    public func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    public func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = AudioDocumentPickerFactory.make(contentTypes: contentTypes,
                                                     allowsMultipleSelection: allowsMultipleSelection)
        picker.delegate = context.coordinator
        return picker
    }

    public func updateUIViewController(_ picker: UIDocumentPickerViewController, context: Context) {
        context.coordinator.parent = self
        picker.allowsMultipleSelection = allowsMultipleSelection
    }

    @MainActor
    public final class Coordinator: NSObject, UIDocumentPickerDelegate {
        var parent: AudioDocumentPicker
        init(parent: AudioDocumentPicker) { self.parent = parent }

        public func documentPicker(_ controller: UIDocumentPickerViewController,
                                   didPickDocumentsAt urls: [URL]) {
            parent.onPick(urls)
        }

        public func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.onCancel()
        }
    }
}
#endif

package struct AudioLibraryEditView: View {
    let item: AudioLibraryItem
    @ObservedObject var model: AudioLibraryViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var artist: String
    @State private var summary: String
    @State private var tags: String
    @State private var favorite: Bool
    @State private var showsArtworkImporter = false
    @State private var photo: PhotosPickerItem?
    @State private var original: URL?
    @State private var cover = CoverChange.keep
    @State private var working = false
    @State private var errorText: String?

    package init(item: AudioLibraryItem, model: AudioLibraryViewModel) {
        self.item = item; self.model = model
        _title = State(initialValue: item.asset.metadata.title)
        _artist = State(initialValue: item.asset.metadata.artist ?? "")
        _summary = State(initialValue: item.summary)
        _tags = State(initialValue: item.tags.joined(separator: ", "))
        _favorite = State(initialValue: item.isFavorite)
    }

    package var body: some View {
        NavigationStack {
            Form {
                Section("封面") {
                    HStack(spacing: 18) {
                        ZStack {
                            Color.secondary.opacity(0.08)
                            Image(systemName: "music.note").foregroundStyle(.secondary)
                            switch cover {
                            case .replace(let data):
                                if let image = UIImageBridge.image(data) { image.resizable().scaledToFill() }
                            case .keep:
                                if let original { LocalCover(url: original, size: 320) }
                            case .remove: EmptyView()
                            }
                        }.frame(width: 96, height: 96).clipShape(RoundedRectangle(cornerRadius: 15))
                        VStack(alignment: .leading, spacing: 14) {
                            PhotosPicker(selection: $photo, matching: .images) { Label("从相册选择", systemImage: "photo") }
                            Button("从文件选择", systemImage: "folder") { showsArtworkImporter = true }
                        }.buttonStyle(.borderless)
                    }
                    if hasCover { Button("移除封面", role: .destructive) { cover = .remove } }
                }
                Section("基本资料") {
                    TextField("标题", text: $title)
                    TextField("作者", text: $artist)
                    TextField("简介", text: $summary, axis: .vertical)
                    TextField("标签，以逗号分隔", text: $tags)
                    Toggle("收藏", isOn: $favorite)
                }
                Section("技术信息") {
                    LabeledContent("格式", value: item.asset.metadata.fileFormat?.uppercased() ?? "未知")
                    LabeledContent("采样率", value: item.asset.metadata.sampleRateHz.map { "\(Int($0)) Hz" } ?? "未知")
                    LabeledContent("大小", value: ByteCountFormatter.string(fromByteCount: item.asset.metadata.fileSizeBytes ?? 0,
                                                                             countStyle: .file))
                }
            }
            .navigationTitle("编辑音频")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        working = true
                        Task {
                            defer { working = false }
                            do {
                                _ = try await model.library.edit(id: item.id,
                                    edits: .init(title: title, artist: artist, summary: summary,
                                                 tags: tags.split(separator: ",").map(String.init),
                                                 isFavorite: favorite), cover: cover)
                                model.reload()
                                dismiss()
                            } catch { errorText = "保存失败，请检查可用空间后重试。" }
                        }
                    }.disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .task { original = try? await model.library.artworkURL(id: item.id) }
            .onChange(of: photo) { _, value in
                if let value { loadCover(photo: value) }
            }
            .fileImporter(isPresented: $showsArtworkImporter, allowedContentTypes: [.image]) { result in
                if case let .success(url) = result { loadCover(file: url) }
            }
            .alert("未能更新资料", isPresented: Binding(get: { errorText != nil }, set: { _ in errorText = nil })) {
                Button("好") {}
            } message: { Text(errorText ?? "") }
        }.disabled(working).interactiveDismissDisabled(working)
    }

    private var hasCover: Bool {
        switch cover {
        case .replace: true
        case .remove: false
        case .keep: item.artworkFileName != nil
        }
    }

    private func loadCover(photo: PhotosPickerItem? = nil, file: URL? = nil) {
        working = true
        Task {
            defer { self.photo = nil; working = false }
            do {
                let input = try await photo?.loadTransferable(type: Data.self)
                let jpeg = try await Task.detached(priority: .userInitiated) {
                    if let input { return try CoverCodec.jpeg(data: input) }
                    guard let file else { throw AudioLibraryError.unsupportedFormat }
                    let scoped = file.startAccessingSecurityScopedResource()
                    defer { if scoped { file.stopAccessingSecurityScopedResource() } }
                    return try CoverCodec.jpeg(data: Data(contentsOf: file, options: .mappedIfSafe))
                }.value
                cover = .replace(jpeg)
            } catch { errorText = "无法读取这张图片，请换一张。" }
        }
    }
}

private enum UIImageBridge {
    static func image(_ data: Data) -> Image? {
        #if os(iOS)
        UIImage(data: data).map(Image.init(uiImage:))
        #else
        NSImage(data: data).map(Image.init(nsImage:))
        #endif
    }
}
#endif
