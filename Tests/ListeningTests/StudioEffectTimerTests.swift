import Testing
@testable import PlayerShell

@MainActor @Test func timedEffectsExtendWithoutRestartingAndStopIndependently() async throws {
    var bellEvents = [Bool]()
    var gelEvents = [Bool]()
    let bell = StudioEffectTimer { bellEvents.append($0) }
    let gel = StudioEffectTimer { gelEvents.append($0) }
    bell.add(seconds: 0)
    bell.add(seconds: 86401)
    #expect(bellEvents.isEmpty)
    bell.add(seconds: 1)
    let first = try #require(bell.deadline)
    bell.add(seconds: 5)
    #expect(bell.deadline == first + .seconds(5))
    gel.toggle()
    #expect(gel.deadline == nil)
    gel.add(seconds: 1)
    try await Task.sleep(for: .milliseconds(1300))
    #expect(gelEvents == [true, false])
    #expect(gel.deadline == nil)
    #expect(bellEvents == [true])
    bell.stop()
    #expect(bell.deadline == nil)
    #expect(bellEvents == [true, false])
}

@MainActor @Test func stoppingClearsTimedPlaybackBeforeRestart() async throws {
    var events = [Bool]()
    let timer = StudioEffectTimer { events.append($0) }
    timer.add(seconds: 1)
    timer.toggle()
    timer.toggle()
    try await Task.sleep(for: .milliseconds(1300))
    #expect(timer.active && timer.deadline == nil)
    timer.add(seconds: 86400)
    #expect(timer.deadline != nil)
    timer.stop()
    #expect(events == [true, false, true, false])
}
