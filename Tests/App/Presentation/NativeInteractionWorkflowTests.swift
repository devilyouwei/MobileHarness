import Agents
import Foundation
import Gateway
import PlatformKit
import StorageCore
import Testing

@testable import Actions
@testable import UI

@MainActor private final class HeldInteraction {
    var calls: [[String: String]] = []
    var cameraFacings: [CameraDirection?] = []
    var cameraMediaIDs: [String?] = []
    var cameraCalls: [CameraInput.Operation] = []
    var pending: CheckedContinuation<Void, any Error>?
    let started = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    var hold = true
    func perform(_ intent: [String: String]) async throws {
        calls.append(intent)
        try await wait()
    }
    func performCamera(
        _ operation: CameraInput.Operation, facing: CameraDirection?,
        mediaID: String? = nil
    )
        async throws
    {
        cameraMediaIDs.append(mediaID)
        cameraCalls.append(operation)
        cameraFacings.append(facing)
        try await wait()
    }
    private func wait() async throws {
        if hold {
            hold = false
            try await withCheckedThrowingContinuation {
                pending = $0
                started.continuation.yield(())
            }
        }
    }
    func finish(throwing error: (any Error)? = nil) {
        if let error { pending?.resume(throwing: error) } else { pending?.resume() }
        pending = nil
    }
}
@Test @MainActor func manualMotorIntentCoalescesAndStopFencesOldRequests() async throws {
    let host = HeldInteraction()
    let state = BluetoothSettingsState()
    var fences = 0
    let controls = BluetoothInteractionWorkflow(
        state: state, initialFence: UUID().uuidString,
        fenceStop: {
            fences += 1
            return UUID().uuidString
        },
        perform: {
            try await host.perform($0)
            return .completed
        })
    var started = host.started.stream.makeAsyncIterator()
    controls.connect("device_1")
    await started.next()
    controls.stopMotorControl()
    #expect(host.calls.count == 1)
    for value in [0.1, 0.5, 0.9] { controls.setMotorVelocity(id: 1, value: value) }
    controls.stopMotorControl()
    host.finish(throwing: CancellationError())
    await controls.waitUntilIdle()
    #expect(fences == 2)
    #expect(host.calls.map { $0["operation"] } == ["connect"])
    #expect(state.error == nil)
    controls.setMotorVelocity(id: 1, value: 0.5)
    await controls.waitUntilIdle()
    #expect(host.calls.last?["value"] == "0.5")
    await controls.shutdown()
}
@Test @MainActor func deviceStopDoesNotWaitForOrdinaryRequestCompletion() async throws {
    let host = HeldInteraction()
    let controls = BluetoothInteractionWorkflow(
        state: BluetoothSettingsState(), initialFence: UUID().uuidString,
        fenceStop: { UUID().uuidString },
        perform: {
            try await host.perform($0)
            return .completed
        })
    var started = host.started.stream.makeAsyncIterator()
    controls.connect("device_1")
    await started.next()
    controls.disconnect()
    for _ in 0..<1000 {
        if host.calls.count == 2 { break }
        await Task.yield()
    }
    #expect(host.pending != nil)
    #expect(host.calls.map { $0["operation"] } == ["connect", "disconnect"])
    host.finish()
    await controls.waitUntilIdle()
    await controls.shutdown()
}
@Test @MainActor func cameraCommandRejectsOverlapAndRecoversAfterFailure() async throws {
    let host = HeldInteraction()
    let ui = UIContainer()
    try ui.start()
    let state = ui.camera.state
    #expect(!state.isEnabled)
    let activity = CameraActivityState(presentation: ui.camera)
    let controls = CameraInteractionWorkflow(
        presentation: ui.camera, activityState: activity,
        perform: { input in
            let (operation, facing, mediaID) = (input.operation, input.facing, input.previewID)
            try await host.performCamera(operation, facing: facing, mediaID: mediaID)
        })
    var started = host.started.stream.makeAsyncIterator()
    controls.toggle()
    await started.next()
    controls.switchCamera()
    #expect(host.cameraCalls.count == 1)
    #expect(state.controlMessage != nil)
    #expect(state.message == nil)
    #expect(state.controlBusy)
    host.finish(throwing: CancellationError())
    await controls.waitUntilIdle()
    #expect(!state.controlBusy)
    #expect(state.controlMessage == nil)
    controls.retry()
    await controls.waitUntilIdle()
    #expect(host.cameraCalls == [.open, .retry])
    activity.enabled = true
    controls.switchCamera()
    await controls.waitUntilIdle()
    activity.facing = .back
    controls.switchCamera()
    await controls.waitUntilIdle()
    #expect(host.cameraFacings == [nil, nil, .back, .front])
}

@Test @MainActor func photoUIControlsPreserveSelectedIDAndAllowRetryAfterFailure() async throws {
    let host = HeldInteraction()
    let ui = UIContainer()
    try ui.start()
    let state = ui.camera.state
    let controls = CameraInteractionWorkflow(
        presentation: ui.camera, activityState: .init(presentation: ui.camera),
        perform: { input in
            try await host.performCamera(input.operation, facing: input.facing, mediaID: input.previewID)
        })
    let original = "preview_1"
    let replacement = "preview_2"
    var started = host.started.stream.makeAsyncIterator()
    controls.savePhoto(original)
    await started.next()
    controls.savePhoto(replacement)
    #expect(host.cameraCalls == [.savePhoto])
    #expect(host.cameraMediaIDs == [original])
    #expect(state.photoMessage != nil)
    #expect(state.message == nil)
    host.finish(throwing: CancellationError())
    await controls.waitUntilIdle()
    controls.savePhoto(replacement)
    await controls.waitUntilIdle()
    #expect(host.cameraCalls == [.savePhoto, .savePhoto])
    #expect(host.cameraMediaIDs == [original, replacement])
}

@Test @MainActor func committedPhotoSaveIsVisibleWhenLaterRequestCompletionFails() async throws {
    let ui = UIContainer()
    try ui.start()
    let state = ui.camera.state
    let id = "preview_1"
    let activity = CameraActivityState(presentation: ui.camera)
    var calls = 0
    let controls = CameraInteractionWorkflow(
        presentation: ui.camera, activityState: activity,
        perform: { input in
            let selected = input.previewID
            calls += 1
            activity.savedMediaID = selected
            activity.savedPreviewID = selected
            throw CancellationError()
        })
    controls.savePhoto(id)
    await controls.waitUntilIdle()
    #expect(calls == 1)
    #expect(state.savedMediaID == id)
    #expect(state.photoMessage?.hasPrefix("Saved in the app album") == true)
}

@Test(arguments: [UIRequestError.stale, .unavailable, .consumerEnded])
@MainActor func interruptedCameraRequestOffersRetryAndReleasesBusyState(_ failure: UIRequestError) async throws {
    let ui = UIContainer()
    try ui.start()
    var attempts = 0
    let controls = CameraInteractionWorkflow(
        presentation: ui.camera, activityState: .init(presentation: ui.camera),
        perform: { _ in
            attempts += 1
            if attempts == 1 { throw failure }
            ui.camera.present(.message(nil))
        })
    controls.open()
    await controls.waitUntilIdle()
    #expect(ui.camera.state.message == "The app changed state and ended the request. Try again.")
    #expect(!ui.camera.state.controlBusy)
    controls.retry()
    await controls.waitUntilIdle()
    #expect(attempts == 2)
    #expect(ui.camera.state.message == nil)
    await controls.shutdown()
    await ui.stop()
}

@Test @MainActor func cameraOverlapHintClearsOnCompletionWithoutReplacingDeviceFailure() async throws {
    let ui = UIContainer()
    try ui.start()
    let state = ui.camera.state
    let host = HeldInteraction()
    let controls = CameraInteractionWorkflow(
        presentation: ui.camera, activityState: .init(presentation: ui.camera),
        perform: { input in
            try await host.performCamera(input.operation, facing: input.facing, mediaID: input.previewID)
        })
    var started = host.started.stream.makeAsyncIterator()
    controls.toggle()
    // Busy is visible synchronously, before the asynchronous dispatch starts.
    #expect(state.controlBusy)
    await started.next()
    state.present(.message("设备中断"))
    controls.retry()
    #expect(state.controlMessage != nil)
    #expect(state.message == "设备中断")
    #expect(host.cameraCalls == [.open])
    host.finish()
    await controls.waitUntilIdle()
    #expect(!state.controlBusy)
    #expect(state.controlMessage == nil)
    #expect(state.message == "设备中断")
    controls.retry()
    await controls.waitUntilIdle()
    #expect(host.cameraCalls == [.open, .retry])
    await ui.stop()
}
