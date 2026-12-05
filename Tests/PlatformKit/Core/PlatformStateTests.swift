import Foundation
import Testing

@testable import PlatformKit

@Test @MainActor func nativeClockReturnsOneInstantAndZoneWithoutEncodingContext() throws {
    let date = Date(timeIntervalSince1970: 1_796_356_800)
    let zone = try #require(TimeZone(identifier: "Asia/Shanghai"))
    let native = NativeSystemCapabilities(now: { date }, timeZone: { zone })
    let value = try native.clock()
    #expect(value.date == date && value.timeZone == zone)
}

@Test @MainActor func nativeClockRejectsNonfiniteInput() throws {
    let zone = try #require(TimeZone(secondsFromGMT: 0))
    let native = NativeSystemCapabilities(now: { Date(timeIntervalSince1970: .infinity) }, timeZone: { zone })
    #expect(throws: NativeClockError.invalidTimestamp) { _ = try native.clock() }
}

@Test func nativeAudioInterruptionKeepsUnknownAndRejectsOldSessionEvents() {
    let observation = NativeAudioInterruption()
    #expect(observation.snapshot() == nil)
    let first = observation.begin()
    observation.accept(true, generation: first)
    #expect(observation.snapshot() == true)
    observation.accept(false, generation: first)
    #expect(observation.snapshot() == false)
    observation.accept(nil, generation: first)
    #expect(observation.snapshot() == nil)
    observation.end()
    let second = observation.begin()
    observation.accept(true, generation: first)
    #expect(observation.snapshot() == nil)
    observation.accept(true, generation: second)
    #expect(observation.snapshot() == true)
}

@Test func nativeNetworkCallbacksRetainLatestAndRejectRetiredGeneration() {
    let observation = NativeNetworkObservation()
    #expect(observation.snapshot().reading.observedAt == nil)
    let first = observation.begin()
    observation.accept(.init(status: "satisfied", interfaces: ["wifi"]), generation: first)
    #expect(observation.snapshot().reading.status == "satisfied")
    observation.end()
    let second = observation.begin()
    observation.accept(.init(status: "unsatisfied"), generation: first)
    #expect(observation.snapshot().reading.status == "unknown")
    observation.accept(.init(status: "requiresConnection", expensive: true), generation: second)
    #expect(observation.snapshot().reading.status == "requiresConnection")
    #expect(observation.snapshot().reading.expensive == true)
}
