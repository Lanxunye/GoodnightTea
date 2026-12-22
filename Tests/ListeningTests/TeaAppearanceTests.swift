import Testing
import SwiftUI
@testable import PlayerShell

struct TeaAppearanceTests {
    @Test func manualModesIgnoreSchedule() {
        #expect(TeaAppearanceMode.system.scheme(minute: 50, start: 0, end: 60) == nil)
        #expect(TeaAppearanceMode.light.scheme(minute: 50, start: 0, end: 60) == .light)
        #expect(TeaAppearanceMode.dark.scheme(minute: 90, start: 0, end: 60) == .dark)
    }

    @Test func scheduleBoundaries() {
        for minute in 0..<1440 {
            let mode = TeaAppearanceMode.scheduled
            #expect(mode.scheme(minute: minute, start: 1320, end: 420) ==
                    ((420..<1320).contains(minute) ? ColorScheme.light : .dark))
            #expect(mode.scheme(minute: minute, start: 0, end: 90) ==
                    (minute < 90 ? ColorScheme.dark : .light))
            #expect(mode.scheme(minute: minute, start: 400, end: 400) == .light)
        }
    }
}
