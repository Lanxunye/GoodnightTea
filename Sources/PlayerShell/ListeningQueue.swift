import Foundation
import TeaAudioCore
import TeaLibrary

enum ListeningMode: String, CaseIterable, Codable {
    case sequential = "顺序播放", repeatAll = "列表循环", repeatOne = "单曲循环"
    case shuffle = "随机播放", once = "单曲播放"
    var icon: String {
        switch self {
        case .sequential: "arrow.right"
        case .repeatAll: "repeat"
        case .repeatOne: "repeat.1"
        case .shuffle: "shuffle"
        case .once: "stop.circle"
        }
    }
}

enum TrackOrder: String, CaseIterable, Codable {
    case newest = "最新导入", oldest = "最早导入", title = "名称正序", reverseTitle = "名称倒序"
    case shortest = "时长从短到长", longest = "时长从长到短", manual = "手动排序"
    var sort: AudioLibrarySort {
        switch self {
        case .newest, .oldest, .manual: .importedAt
        case .title, .reverseTitle: .title
        case .shortest, .longest: .duration
        }
    }
    var ascending: Bool { self == .oldest || self == .title || self == .shortest }
}

struct ListeningQueue {
    struct Preferences: Codable {
        var mode: ListeningMode = .sequential
        var order: TrackOrder = .newest
        var manualIDs: [UUID] = []
        var selectedID: UUID?
        var rate: Double = 1
    }

    private(set) var preferences: Preferences
    private(set) var tracks: [AudioLibraryItem] = []
    private var remaining: [UUID] = []
    private var history: [UUID] = []
    var mode: ListeningMode { preferences.mode }
    var order: TrackOrder { preferences.order }
    var current: AudioLibraryItem? { tracks.first { $0.id == preferences.selectedID } }
    var index: Int? { tracks.firstIndex { $0.id == preferences.selectedID } }

    init(preferences: Preferences = .init()) { self.preferences = preferences }

    // Input already uses the library's stable sort, including its UUID tie-break.
    mutating func replace(with items: [AudioLibraryItem]) {
        let playable = items.filter { $0.fileState == .available }
        let oldIDs = Set(tracks.map(\.id))
        let newIDs = Set(playable.map(\.id))
        if order == .manual {
            var lookup = Dictionary(uniqueKeysWithValues: playable.map { ($0.id, $0) })
            tracks = preferences.manualIDs.compactMap { lookup.removeValue(forKey: $0) }
            tracks += playable.filter { lookup[$0.id] != nil }
        } else { tracks = playable }
        if current == nil { preferences.selectedID = tracks.first?.id }
        if oldIDs != newIDs { resetShuffle() }
    }

    mutating func move(from offsets: IndexSet, to destination: Int) {
        let moving = offsets.map { tracks[$0] }
        for index in offsets.reversed() { tracks.remove(at: index) }
        let target = destination - offsets.filter { $0 < destination }.count
        tracks.insert(contentsOf: moving, at: target)
        preferences.manualIDs = tracks.map(\.id)
        preferences.order = .manual
    }

    mutating func setOrder(_ value: TrackOrder) {
        if value == .manual && preferences.manualIDs.isEmpty { preferences.manualIDs = tracks.map(\.id) }
        preferences.order = value
    }
    mutating func setRate(_ value: Double) { preferences.rate = value }
    mutating func setMode(_ value: ListeningMode) {
        preferences.mode = value
        resetShuffle()
    }
    mutating func select(_ id: UUID) {
        guard tracks.contains(where: { $0.id == id }) else { return }
        preferences.selectedID = id
        resetShuffle()
    }
    private mutating func resetShuffle() {
        remaining = tracks.map(\.id).filter { $0 != preferences.selectedID }.shuffled()
        history = []
    }

    @discardableResult
    mutating func advance(previous: Bool = false, automatic: Bool = false) -> AudioLibraryItem? {
        guard let index, let current else { return nil }
        if automatic {
            if mode == .once { return nil }
            if mode == .repeatOne { return current }
            if mode == .sequential && index == tracks.count - 1 { return nil }
        }
        if mode == .shuffle && tracks.count > 1 {
            if previous, let last = history.popLast() {
                remaining.append(current.id)
                preferences.selectedID = last
            } else {
                if remaining.isEmpty {
                    remaining = tracks.map(\.id).filter { $0 != current.id }.shuffled()
                }
                history.append(current.id)
                if history.count > tracks.count { history.removeFirst() }
                preferences.selectedID = remaining.removeLast()
            }
        } else {
            let next = (index + (previous ? -1 : 1) + tracks.count) % tracks.count
            preferences.selectedID = tracks[next].id
        }
        return self.current
    }
}
