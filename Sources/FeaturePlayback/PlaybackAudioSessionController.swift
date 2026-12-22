import AVFoundation
import TeaAudioCore
import Foundation

/// The sole AVAudioSession owner for the app. Feature modules receive this through the
/// AudioSessionCoordinating protocol and cannot configure or deactivate the session themselves.
public actor PlaybackAudioSessionController: AudioSessionCoordinating {
    public static let shared = PlaybackAudioSessionController()
    private var clients: Set<AudioSessionClient> = []

    public init() {}

    public func acquire(for client: AudioSessionClient) async throws {
        try Task.checkCancellation()
        guard !clients.contains(client) else { return }
        guard !clients.contains(.studioMicrophone), client != .studioMicrophone || clients.isEmpty else {
            throw ContractError.underlying("请先停止其他声音，再使用麦克风。")
        }
#if os(iOS)
        if clients.isEmpty {
            let session = AVAudioSession.sharedInstance()
            // Playback already supports AirPlay and A2DP. The corresponding category options
            // are intended for other categories and can produce OSStatus -50 on physical devices.
            do {
                try session.setCategory(client == .studioMicrophone ? .record : .playback, mode: .default, options: [])
            } catch {
                throw ContractError.underlying("Unable to configure playback audio session: \(error)")
            }
            do {
                try session.setActive(true)
            } catch {
                throw ContractError.underlying("Unable to activate playback audio session: \(error)")
            }
        }
#endif
        clients.insert(client)
    }

    public func release(for client: AudioSessionClient) async {
        clients.remove(client)
#if os(iOS)
        if clients.isEmpty {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
#endif
    }

    public func activeClients() -> Set<AudioSessionClient> { clients }
}
