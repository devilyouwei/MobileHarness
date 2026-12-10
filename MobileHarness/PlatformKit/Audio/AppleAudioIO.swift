#if os(iOS)
    import AVFAudio
    import AVFoundation
    import Foundation
    import OSLog
    import Synchronization

    public struct AudioIOCleanupError: Error, Sendable {
        public let primary: any Error
        public let cleanup: any Error
    }

    private final class PlaybackTelemetry: Sendable {
        let value = Mutex((samples: [Float](), sampleRate: 24_000))
    }

    public struct PlaybackPCM: Sendable {
        public let samples: [Float]
        public let sampleRate: Int
        public init(samples: [Float], sampleRate: Int) {
            self.samples = samples
            self.sampleRate = sampleRate
        }
    }

    /// Synchronous configuration shared by native callers, on each caller's existing executor.
    func configureNativeAudioSession() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try session.setAllowHapticsAndSystemSoundsDuringRecording(true)
        try session.setActive(true)
    }

    /// All output graph mutation is serialized away from MainActor. Native calls do not suspend.
    private actor NativePlaybackGraph {
        private struct ScheduledBuffer {
            let id: UUID
            let pcm: AVAudioPCMBuffer
            let start: AVAudioFramePosition
            let completed: @Sendable () -> Void
        }
        private lazy var engine = AVAudioEngine()
        private lazy var player = AVAudioPlayerNode()
        private var installed = false
        private var rate: Int?
        private var capturing = false
        private var configurationObserver: (any NSObjectProtocol)?
        private var configurationGate: AudioCaptureConfigurationGate?
        private var configurationTask: Task<Void, Never>?
        private var echoCancellation = AudioCaptureContext.EchoCancellation.unavailable
        private var token: String?
        private var adjustment: AudioPlaybackControl.Adjustment?
        private var ramp: Task<Void, Never>?
        private var graphID = UUID()
        private var pending: [ScheduledBuffer] = []
        private var nextFrame: AVAudioFramePosition = 0
        private var pausedFrame: AVAudioFramePosition = 0
        private let telemetry: PlaybackTelemetry
        init(telemetry: PlaybackTelemetry) { self.telemetry = telemetry }
        private func install() {
            guard !installed else { return }
            engine.attach(player)
            let telemetry = telemetry
            engine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { @Sendable buffer, _ in
                guard let samples = buffer.floatChannelData?[0] else { return }
                let count = min(Int(buffer.frameLength), AudioSpectrum.sampleCount)
                let values = Array(UnsafeBufferPointer(start: samples, count: count))
                telemetry.value.withLock { $0 = (values, Int(buffer.format.sampleRate)) }
            }
            installed = true
        }
        func begin(_ id: String, configureSession: Bool) throws {
            guard token == nil else { throw AudioIOError.busy }
            token = id
            adjustment = nil
            player.volume = 1
            if configureSession && !engine.isRunning { try activateOutputSession() }
        }
        private func activateOutputSession() throws {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
        }
        private func connect(_ sampleRate: Int) throws -> AVAudioFormat {
            install()
            guard
                let format = AVAudioFormat(
                    commonFormat: .pcmFormatFloat32, sampleRate: Double(sampleRate), channels: 1, interleaved: false)
            else { throw AudioIOError.invalidFormat }
            if rate != sampleRate {
                player.stop()
                engine.stop()
                engine.connect(player, to: engine.mainMixerNode, format: format)
                rate = sampleRate
            }
            return format
        }
        func schedule(
            _ pcm: PlaybackPCM, token id: String, control: AudioPlaybackControl?,
            onPaused: @escaping @Sendable () -> Void,
            completed: @escaping @Sendable () -> Void
        ) throws -> Bool {
            guard token == id else { throw CancellationError() }
            guard !pcm.samples.isEmpty, pcm.samples.count <= 262_144, pcm.samples.allSatisfy(\.isFinite),
                (8000...192000).contains(pcm.sampleRate)
            else { throw AudioIOError.invalidFormat }
            if capturing { try validateEchoCancellation() }
            // Keep the stream's render format across a duplex-to-output handoff.
            let format = try connect(rate ?? (capturing ? 24000 : pcm.sampleRate))
            guard
                let sourceFormat = AVAudioFormat(
                    commonFormat: .pcmFormatFloat32, sampleRate: Double(pcm.sampleRate), channels: 1, interleaved: false
                ),
                let buffer = AVAudioPCMBuffer(
                    pcmFormat: sourceFormat, frameCapacity: AVAudioFrameCount(pcm.samples.count)),
                let destination = buffer.floatChannelData?[0]
            else { throw AudioIOError.invalidFormat }
            buffer.frameLength = AVAudioFrameCount(pcm.samples.count)
            pcm.samples.withUnsafeBufferPointer { source in
                if let base = source.baseAddress { destination.update(from: base, count: source.count) }
            }
            let rendered: AVAudioPCMBuffer
            if sourceFormat.sampleRate != format.sampleRate {
                guard let converter = AVAudioConverter(from: sourceFormat, to: format),
                    let converted = AVAudioPCMBuffer(
                        pcmFormat: format,
                        frameCapacity: AVAudioFrameCount(
                            ceil(Double(buffer.frameLength) * format.sampleRate / sourceFormat.sampleRate)) + 16)
                else { throw AudioIOError.invalidFormat }
                var supplied = false
                var failure: NSError?
                let status = converter.convert(to: converted, error: &failure) { _, state in
                    if supplied {
                        state.pointee = .endOfStream
                        return nil
                    }
                    supplied = true
                    state.pointee = .haveData
                    return buffer
                }
                if let failure { throw failure }
                guard status != .error, converted.frameLength > 0 else { throw AudioIOError.invalidFormat }
                rendered = converted
            } else {
                rendered = buffer
            }
            if !engine.isRunning { try engine.start() }
            enqueue(rendered, completed: completed)
            return adjustPlayback(token: id, control: control, hasAudio: true, onPaused: onPaused)
        }
        private func renderedFrame() -> AVAudioFramePosition {
            guard let nodeTime = player.lastRenderTime, let time = player.playerTime(forNodeTime: nodeTime) else {
                return pausedFrame
            }
            return max(pausedFrame, time.sampleTime)
        }
        private func enqueue(_ pcm: AVAudioPCMBuffer, completed: @escaping @Sendable () -> Void) {
            // Keep each buffer's player-time origin so a graph handoff can trim the audible prefix.
            let start: AVAudioFramePosition
            let frame = player.isPlaying ? renderedFrame() : 0
            if frame > nextFrame {
                let quantum = AVAudioSession.sharedInstance().ioBufferDuration * pcm.format.sampleRate
                start = frame + AVAudioFramePosition(quantum.rounded(.up))
            } else {
                start = nextFrame
            }
            let id = UUID()
            let graph = graphID
            pending.append(.init(id: id, pcm: pcm, start: start, completed: completed))
            nextFrame = start + AVAudioFramePosition(pcm.frameLength)
            player.scheduleBuffer(
                pcm, at: AVAudioTime(sampleTime: start, atRate: pcm.format.sampleRate),
                completionCallbackType: .dataPlayedBack
            ) { @Sendable [weak self] _ in
                Task { await self?.completeBuffer(id, graph: graph) }
            }
        }
        private func completeBuffer(_ id: UUID, graph: UUID) {
            guard graphID == graph, let index = pending.firstIndex(where: { $0.id == id }) else { return }
            pending.remove(at: index).completed()
        }
        func adjustPlayback(
            token id: String, control: AudioPlaybackControl?, hasAudio: Bool, onPaused: @escaping @Sendable () -> Void
        ) -> Bool {
            guard token == id else { return false }
            let target = control?.adjustment ?? .playing(volume: 1)
            let previous = adjustment
            let changed = previous != target
            if changed {
                adjustment = target
                ramp?.cancel()
            }
            switch target {
            case .playing(let volume):
                let gain = volume.isFinite ? min(max(volume, 0), 1) : 1
                if hasAudio && engine.isRunning && !player.isPlaying {
                    if previous == nil { player.volume = gain }
                    player.play()
                    startRamp(to: gain, token: id)
                } else if changed, player.isPlaying {
                    startRamp(to: gain, token: id)
                }
                if player.isPlaying { control?.confirmPlaying(true) }
            case .paused:
                if changed, player.isPlaying {
                    startRamp(to: 0, token: id) {
                        control?.confirmPlaying(false)
                        onPaused()
                    }
                } else if !player.isPlaying {
                    player.volume = 0
                    control?.confirmPlaying(false)
                    if changed { onPaused() }
                }
            }
            return player.isPlaying
        }
        private func startRamp(to gain: Float, token id: String, onPaused: (@Sendable () -> Void)? = nil) {
            ramp?.cancel()
            let volume = player.volume
            if volume == gain {
                if let onPaused {
                    pausedFrame = renderedFrame()
                    player.pause()
                    onPaused()
                }
                return
            }
            ramp = Task {
                do {
                    let clock = ContinuousClock()
                    let started = clock.now
                    for step in 1...AudioPlaybackRamp.steps {
                        try await clock.sleep(until: started + .milliseconds(step * AudioPlaybackRamp.stepMilliseconds))
                        try Task.checkCancellation()
                        guard token == id else { return }
                        player.volume = AudioPlaybackRamp.volume(from: volume, to: gain, step: step)
                    }
                    if let onPaused {
                        pausedFrame = renderedFrame()
                        player.pause()
                        onPaused()
                    }
                } catch { return }
            }
        }
        func prepareCapture() throws -> AudioCaptureContext.EchoCancellation {
            engine.stop()
            // Retain configured I/O on startup retry; toggling VPIO repeats route negotiation.
            if echoCancellation == .voiceProcessing, isEchoCancellationActive() { return echoCancellation }
            echoCancellation = try AudioEchoCancellationSelection.select {
                try configureNativeAudioSession()
                if !engine.inputNode.isVoiceProcessingEnabled {
                    try engine.inputNode.setVoiceProcessingEnabled(true)
                }
                engine.inputNode.isVoiceProcessingBypassed = false
                return voiceProcessingEnabled()
            }
            return echoCancellation
        }
        private func voiceProcessingEnabled() -> Bool {
            engine.inputNode.isVoiceProcessingEnabled && engine.outputNode.isVoiceProcessingEnabled
                && !engine.inputNode.isVoiceProcessingBypassed
        }
        func isEchoCancellationActive() -> Bool {
            let session = AVAudioSession.sharedInstance()
            return echoCancellation == .voiceProcessing
                && session.category == .playAndRecord && session.mode == .voiceChat
                && voiceProcessingEnabled()
        }
        private func validateEchoCancellation() throws {
            if echoCancellation != .unavailable && !isEchoCancellationActive() { throw AudioIOError.interrupted }
        }
        func startCapture(source: MicrophoneCapture, readiness: AudioCaptureReadiness, admission: PlatformAdmission?)
            async throws
        {
            guard !capturing else { throw AudioIOError.busy }
            engine.stop()
            install()
            _ = try connect(24000)
            let node = engine.inputNode
            let format = node.outputFormat(forBus: 0)
            guard format.channelCount > 0, format.sampleRate >= 8000 else { throw AudioIOError.invalidFormat }
            let counter = Mutex<UInt64>(0)
            node.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable buffer, when in
                guard source.isActive else { return }
                guard let samplesPointer = buffer.floatChannelData?[0], buffer.frameLength > 0,
                    buffer.frameLength <= 8192
                else {
                    admission?.report("audio.capture", "callback", AudioIOError.invalidFormat)
                    readiness.resolve(.failure(AudioIOError.invalidFormat))
                    source.finish(throwing: AudioIOError.invalidFormat)
                    return
                }
                let stride = buffer.format.isInterleaved ? Int(buffer.format.channelCount) : 1
                let samples = (0..<Int(buffer.frameLength)).map { samplesPointer[$0 * stride] }
                let number = counter.withLock { value in
                    defer { value += 1 }
                    return value
                }
                let frame = MicrophoneFrame(
                    samples: samples, sampleRate: Int(buffer.format.sampleRate), sequence: number,
                    timestamp: when.isHostTimeValid
                        ? AVAudioTime.seconds(forHostTime: when.hostTime)
                        : ProcessInfo.processInfo.systemUptime,
                    capturedAt: .now)
                do {
                    if try source.send(frame) { readiness.resolve(.success(())) }
                } catch {
                    admission?.report("audio.capture", "callback", error)
                    readiness.resolve(.failure(error))
                    source.finish(throwing: error)
                }
            }
            let gate = AudioCaptureConfigurationGate(readiness: readiness, source: source)
            configurationGate = gate
            let notifications = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
            configurationObserver = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
            ) { _ in notifications.continuation.yield(()) }
            configurationTask = Task { [weak self] in
                for await _ in notifications.stream {
                    guard !Task.isCancelled else { return }
                    await self?.inspectCaptureConfiguration(gate: gate, format: format)
                }
            }
            trace("start input=\(format.sampleRate)/\(format.channelCount) echo=\(echoCancellation.rawValue)")
            let route = AVAudioSession.sharedInstance().currentRoute
            trace(
                "ports input=\(route.inputs.map { $0.portType.rawValue }) output=\(route.outputs.map { $0.portType.rawValue })"
            )
            trace(
                "processing input=\(node.isVoiceProcessingEnabled) output=\(engine.outputNode.isVoiceProcessingEnabled) bypass=\(node.isVoiceProcessingBypassed)"
            )
            capturing = true
            do {
                engine.prepare()
                try engine.start()
                trace("start returned running=\(engine.isRunning)")
                inspectCaptureConfiguration(gate: gate, format: format)
                try validateEchoCancellation()
                try await readiness.wait()
                trace("first PCM received running=\(engine.isRunning)")
                try gate.check()
                try validateEchoCancellation()
            } catch {
                trace("start failed \(error)")
                await retireCapture()
                throw error
            }
        }
        private func trace(_ message: String) {
            if ProcessInfo.processInfo.environment["MH_AUDIO_TRACE"] == "1" {
                print("[AudioCapture] " + message)
                fflush(stdout)
            }
        }
        private func inspectCaptureConfiguration(gate: AudioCaptureConfigurationGate, format: AVAudioFormat) {
            guard configurationGate === gate else { return }
            let actual = engine.inputNode.outputFormat(forBus: 0)
            let matches = actual.sampleRate == format.sampleRate && actual.channelCount == format.channelCount
            trace(
                "configuration running=\(engine.isRunning) input=\(actual.sampleRate)/\(actual.channelCount) matches=\(matches)"
            )
            gate.configurationChanged(
                engineRunning: engine.isRunning, formatMatches: matches && isEchoCancellationActive())
        }
        private func retireCapture() async {
            configurationGate?.invalidate()
            configurationGate = nil
            if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
            configurationObserver = nil
            let observation = configurationTask
            configurationTask = nil
            observation?.cancel()
            if capturing { engine.inputNode.removeTap(onBus: 0) }
            capturing = false
            if token == nil { engine.stop() }
            await observation?.value
        }
        func stopCapture(keepPlayback: Bool, control: AudioPlaybackControl?, onPaused: @escaping @Sendable () -> Void)
            async throws
        {
            await retireCapture()
            guard keepPlayback else { return }
            let sampleRate = rate
            let remaining = pending
            let frame = remaining.isEmpty ? 0 : renderedFrame()
            let latency = remaining.isEmpty ? 0 : player.outputPresentationLatency
            let latencyFrames = AVAudioFramePosition((max(0, latency) * Double(sampleRate ?? 0)).rounded(.up))
            ramp?.cancel()
            resetEngine()

            guard let token else {
                try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                return
            }
            do {
                try activateOutputSession()
                if let sampleRate {
                    _ = try connect(sampleRate)
                    for buffer in remaining {
                        let count = Int(buffer.pcm.frameLength)
                        let consumed = AudioPlaybackCursor.consumedFrames(
                            start: buffer.start, count: count, renderedThrough: frame, deviceLatency: latencyFrames)
                        guard consumed < count else {
                            buffer.completed()
                            continue
                        }
                        try enqueueRemaining(buffer, after: consumed)
                    }
                }
                if !pending.isEmpty {
                    try engine.start()
                    _ = adjustPlayback(token: token, control: control, hasAudio: true, onPaused: onPaused)
                }
            } catch let primary {
                resetEngine()
                do {
                    try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                } catch { throw AudioIOCleanupError(primary: primary, cleanup: error) }
                throw primary
            }
        }
        private func enqueueRemaining(_ buffer: ScheduledBuffer, after consumed: Int) throws {
            if consumed == 0 {
                enqueue(buffer.pcm, completed: buffer.completed)
                return
            }
            let count = Int(buffer.pcm.frameLength) - consumed
            guard let tail = AVAudioPCMBuffer(pcmFormat: buffer.pcm.format, frameCapacity: AVAudioFrameCount(count)),
                let source = buffer.pcm.floatChannelData?[0], let destination = tail.floatChannelData?[0]
            else { throw AudioIOError.invalidFormat }
            destination.update(from: source.advanced(by: consumed), count: count)
            tail.frameLength = AVAudioFrameCount(count)
            enqueue(tail, completed: buffer.completed)
        }
        func finish(_ id: String) async {
            guard token == id else { return }
            token = nil
            let transition = ramp
            ramp = nil
            transition?.cancel()
            stopPlayer()
            if !capturing {
                engine.stop()
                rate = nil
            }
            await transition?.value
        }
        func stop(_ id: String?) async {
            guard token == id else { return }
            token = nil
            let transition = ramp
            ramp = nil
            transition?.cancel()
            stopPlayer()
            if !capturing { engine.stop() }
            if !capturing { rate = nil }
            await transition?.value
        }

        func prepareCaptureRetry() {
            // Keep VPIO, but discard format-dependent output taps and player connections.
            if installed { engine.mainMixerNode.removeTap(onBus: 0) }
            installed = false
            engine.detach(player)
            player = AVAudioPlayerNode()
            rate = nil
        }

        func reset() async {
            guard token == nil else { return }
            await retireCapture()
            resetEngine()
        }
        private func stopPlayer() {
            graphID = UUID()
            pending.removeAll()
            nextFrame = 0
            pausedFrame = 0
            adjustment = nil
            if installed { player.stop() }
        }
        private func resetEngine() {
            stopPlayer()
            engine.stop()
            if installed { engine.mainMixerNode.removeTap(onBus: 0) }
            engine = AVAudioEngine()
            player = AVAudioPlayerNode()
            installed = false
            rate = nil
            echoCancellation = .unavailable
        }

    }

    @MainActor
    public protocol AudioInputOutput: AudioCaptureControlling {
        func playbackSpectrum() async -> [Float]?
        func playClip(_ pcm: PlaybackPCM, onStarted: (@MainActor () -> Void)?) async throws
        func playStream(
            control: AudioPlaybackControl?, onStarted: (@MainActor () -> Void)?,
            next: @escaping @MainActor () async throws -> PlaybackPCM?
        ) async throws
        func stopPlayback()
        func waitForPlaybackStop() async
    }
    extension AudioInputOutput {
        public func startCapture() async throws {
            try await startCapture(preferSpatial: false)
        }
        public func playClip(_ pcm: PlaybackPCM) async throws { try await playClip(pcm, onStarted: nil) }
        public func playStream(next: @escaping @MainActor () async throws -> PlaybackPCM?) async throws {
            try await playStream(control: nil, onStarted: nil, next: next)
        }
        public func playStream(
            onStarted: (@MainActor () -> Void)?, next: @escaping @MainActor () async throws -> PlaybackPCM?
        ) async throws {
            try await playStream(control: nil, onStarted: onStarted, next: next)
        }
    }

    /// Owns audio hardware and permission prompts. It has no knowledge of ModelKit or Agents.
    @MainActor
    public final class AppleAudioIO: AudioInputOutput {
        private let deviceEvents: NativeInputBroadcast<NativeAudioEvent>
        private var eventTasks: [Task<Void, Never>] = []
        public func listenEvents() throws -> StateSignalListener<NativeAudioEvent> {
            do {
                try admitAvailability()
                return try deviceEvents.listen(.latest, producer: "platform.audio.events")
            } catch {
                platformAdmission?.report("audio", "listenEvents", error)
                throw error
            }
        }
        private func watchEvents() {
            guard eventTasks.isEmpty else { return }
            let events = deviceEvents
            let admission = platformAdmission
            eventTasks = [
                Task { [weak self] in
                    for await value in NotificationCenter.default.notifications(
                        named: AVAudioSession.interruptionNotification)
                    {
                        guard !Task.isCancelled else { return }
                        guard let self, self.captureToken != nil || self.playbackToken != nil,
                            let raw = (value.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue,
                            AVAudioSession.InterruptionType(rawValue: raw) == .began
                        else { continue }
                        admission?.report("audio", "interrupted", AudioIOError.interrupted)
                        self.captureReadiness?.resolve(.failure(AudioIOError.interrupted))
                        self.captureSource?.finish(throwing: AudioIOError.interrupted)
                        if let token = self.playbackToken {
                            self.failPlayback(token: token, error: AudioIOError.interrupted)
                        }
                        events.send(.interrupted)
                    }
                },
                Task { [weak self] in
                    for await value in NotificationCenter.default.notifications(
                        named: AVAudioSession.routeChangeNotification)
                    {
                        guard !Task.isCancelled else { return }
                        guard let self, self.captureToken != nil || self.playbackToken != nil else { continue }
                        let raw = (value.userInfo?[AVAudioSessionRouteChangeReasonKey] as? NSNumber)?.uintValue
                        let reason = raw.flatMap { AVAudioSession.RouteChangeReason(rawValue: $0) }
                        let previous =
                            (value.userInfo?[AVAudioSessionRouteChangePreviousRouteKey]
                            as? AVAudioSessionRouteDescription).map { Self.routeIdentity($0) }
                        let current = Self.routeIdentity(AVAudioSession.sharedInstance().currentRoute)
                        if self.captureToken != nil, self.captureContext.supportsFullDuplex,
                            !(await self.playback.isEchoCancellationActive())
                        {
                            if let token = self.playbackToken {
                                self.failPlayback(token: token, error: AudioIOError.interrupted)
                            }
                            events.send(.routeChanged)
                            continue
                        }
                        if let event = AudioSessionEventPolicy.routeChange(
                            applicationChange: reason == .categoryChange || reason == .override,
                            unavailable: reason == .noSuitableRouteForCategory, previous: previous, current: current)
                        {
                            if let token = self.playbackToken {
                                self.failPlayback(token: token, error: AudioIOError.interrupted)
                            }
                            events.send(event)
                        }
                    }
                },
                Task { [weak self] in
                    for await _ in NotificationCenter.default.notifications(
                        named: AVAudioSession.mediaServicesWereResetNotification)
                    {
                        guard !Task.isCancelled, let self else { return }
                        let error = NSError(
                            domain: AVFoundationErrorDomain, code: AVError.mediaServicesWereReset.rawValue)
                        admission?.report("audio", "mediaServicesReset", error)
                        self.captureReadiness?.resolve(.failure(error))
                        self.captureSource?.finish(throwing: error)
                        if let token = self.playbackToken { self.failPlayback(token: token, error: error) }
                        events.send(.mediaServicesReset)
                    }
                },
            ]
        }
        private static func routeIdentity(_ route: AVAudioSessionRouteDescription) -> AudioRouteIdentity {
            AudioRouteIdentity(
                inputs: route.inputs.map { "\($0.portType.rawValue):\($0.uid)" },
                outputs: route.outputs.map { "\($0.portType.rawValue):\($0.uid)" })
        }
        private var captureSource: MicrophoneCapture?
        public func listenCapture() async throws -> MicrophoneCaptureInput {
            do {
                try admitAvailability()
                guard captureToken != nil, let captureSource else { throw PlatformError.unavailable }
                return try captureSource.subscribe()
            } catch {
                platformAdmission?.report("audio", "listenCapture", error)
                throw error
            }
        }
        private let admitAvailability: @MainActor () throws -> Void
        private let playback: NativePlaybackGraph
        private var playbackCleanup: Task<Void, Never>?
        private var captureStopOperation: Task<Void, Never>?
        private var stopOperation: Task<Void, Never>?
        private var captureToken: String?
        public private(set) var captureContext = AudioCaptureContext()
        private var captureReadiness: AudioCaptureReadiness?
        private var spatialCapture: SpatialAudioCapture?
        private let log = Logger(subsystem: "dev.mobileharness", category: "AudioCapture")
        private var playbackWaiter: CheckedContinuation<Void, Error>?
        private var playbackToken: String?
        private var playbackControl: AudioPlaybackControl?
        private var playbackPeriods: [AudioPlaybackSnapshot.Period] = []

        public func playbackSnapshot() async -> AudioPlaybackSnapshot { .init(periods: playbackPeriods) }

        private func recordPlaybackStarted() {
            guard playbackPeriods.last?.end != nil || playbackPeriods.isEmpty else { return }
            playbackPeriods.append(.init(start: .now))
            if playbackPeriods.count > 32 { playbackPeriods.removeFirst() }
        }

        private func recordPlaybackEnded() {
            guard let period = playbackPeriods.last, period.end == nil else { return }
            playbackPeriods[playbackPeriods.count - 1] = .init(start: period.start, end: .now)
        }
        private var spaceWaiter: CheckedContinuation<Void, Error>?
        private var scheduled: Set<String> = []
        private var playbackFailure: (any Error)?
        private let telemetry = PlaybackTelemetry()
        public private(set) var cleanupFailure: (any Error)?
        private var ownsSession = false
        private func claim() throws {
            do {
                guard stopOperation == nil else { throw AudioIOError.busy }
                if let cleanupFailure { throw cleanupFailure }
                try admit()
                ownsSession = true
            } catch {
                platformAdmission?.report("audio", "claim", error)
                throw error
            }
        }
        private let admit: @MainActor () throws -> Void
        private let release: @MainActor () -> Void
        private let platformAdmission: PlatformAdmission?
        public init(
            platformAdmission: PlatformAdmission? = nil,
            admitAvailability: @escaping @MainActor () throws -> Void = {},
            admit: @escaping @MainActor () throws -> Void = {}, release: @escaping @MainActor () -> Void = {}
        ) {
            self.platformAdmission = platformAdmission
            deviceEvents = NativeInputBroadcast { error in
                platformAdmission?.report("audio.events", "subscriber", error)
            }
            self.admitAvailability = admitAvailability
            self.admit = admit
            self.release = release
            playback = NativePlaybackGraph(telemetry: telemetry)
        }
        /// Actual mixer-rendered waveform, independent of synthesis progress and packet boundaries.
        /// Nil means cancellation or replacement, so an old meter cannot submit stale bands.
        public func playbackSpectrum() async -> [Float]? {
            guard let token = playbackToken else { return AudioSpectrum.silence }
            guard let period = playbackPeriods.last, period.end == nil else { return AudioSpectrum.silence }
            let value = telemetry.value.withLock { $0 }
            guard
                let spectrum = try? await AudioSpectrum.measureOffMain(value.samples, sampleRate: value.sampleRate),
                playbackToken == token
            else { return nil }
            return spectrum
        }

        public func requestPermissions() async throws {
            do {
                let granted = await AVAudioApplication.requestRecordPermission()
                guard granted else { throw AudioIOError.microphoneDenied }
            } catch {
                platformAdmission?.report("audio", "requestPermissions", error)
                throw error
            }
        }

        public func startCapture(preferSpatial: Bool = false) async throws {
            do {
                await stop()
                try claim()
                let token = UUID().uuidString
                captureToken = token
                do {
                    try Task.checkCancellation()
                    try prepareCaptureSession(token: token)
                    let audio = AVAudioSession.sharedInstance()
                    let input = captureInput(audio)
                    var spatialSupport: AudioCaptureContext.SpatialSupport = .unknown
                    var fallback: AudioCaptureContext.Fallback?
                    captureContext = AudioCaptureContext(input: input)
                    if preferSpatial, audio.currentRoute.inputs.contains(where: { $0.portType == .builtInMic }) {
                        let backend = SpatialAudioCapture(admission: platformAdmission)
                        spatialCapture = backend
                        do {
                            if let source = try await backend.start() {
                                guard captureToken == token, !Task.isCancelled else {
                                    await backend.stop()
                                    throw CancellationError()
                                }
                                captureContext = AudioCaptureContext(
                                    input: captureInput(audio), spatialSupport: .supported)
                                watchEvents()
                                captureSource = source
                                return
                            }
                            spatialSupport = await backend.supportsSpatialCapture == false ? .unsupported : .unknown
                            fallback = spatialSupport == .unsupported ? .unsupported : .startupFailed
                        } catch {
                            await backend.stop()
                            guard captureToken == token, !Task.isCancelled, !(error is CancellationError) else {
                                throw CancellationError()
                            }
                            spatialSupport = await backend.supportsSpatialCapture == true ? .supported : .unknown
                            platformAdmission?.report("audio.spatial", "start", error)
                            fallback = .startupFailed
                            log.warning(
                                "Spatial capture startup failed; retrying mono: \(String(describing: error), privacy: .public)"
                            )
                        }
                        guard captureToken == token, !Task.isCancelled else { throw CancellationError() }
                        spatialCapture = nil
                        // Release the failed spatial graph before reconfiguring and starting the mono engine.
                        try prepareCaptureSession(token: token)
                    } else if preferSpatial {
                        spatialSupport = .inputUnavailable
                        fallback = .inputUnavailable
                    }
                    captureContext = AudioCaptureContext(
                        input: captureInput(audio), spatialSupport: spatialSupport, fallback: fallback)
                    captureSource?.finish()
                    var recovery = AudioCaptureStartupRecovery()
                    while true {
                        try Task.checkCancellation()
                        guard captureToken == token else { throw CancellationError() }
                        let echo = try await playback.prepareCapture()
                        let duplex = AudioCaptureDuplexSelection.supportsFullDuplex(echoCancellation: echo)
                        let source = MicrophoneCapture(supportsFullDuplex: duplex)
                        captureSource = source
                        let readiness = AudioCaptureReadiness()
                        captureReadiness = readiness
                        watchEvents()
                        do {
                            try await playback.startCapture(
                                source: source, readiness: readiness, admission: platformAdmission)
                        } catch {
                            source.finish(throwing: error)
                            guard captureToken == token, !Task.isCancelled, recovery.admit(error) else { throw error }
                            // Reconnect using fresh formats without recreating/re-enabling the I/O unit.
                            await playback.prepareCaptureRetry()
                            log.info("Capture graph configuration changed during startup; rebuilding once")
                            continue
                        }
                        guard captureToken == token, !Task.isCancelled else { throw CancellationError() }
                        captureContext = AudioCaptureContext(
                            input: captureInput(audio), spatialSupport: spatialSupport,
                            fallback: fallback, supportsFullDuplex: duplex, echoCancellation: echo)
                        log.info("Capture echo cancellation: \(echo.rawValue, privacy: .public)")
                        return
                    }
                } catch {
                    let primary = error
                    guard captureToken == token else { throw primary }
                    await stop()
                    if let cleanupFailure { throw AudioIOCleanupError(primary: primary, cleanup: cleanupFailure) }
                    throw primary
                }
            } catch {
                platformAdmission?.report("audio", "startCapture", error)
                throw error
            }
        }
        private func prepareCaptureSession(token: String) throws {
            try Task.checkCancellation()
            guard captureToken == token else { throw CancellationError() }
            try configureNativeAudioSession()
        }
        private func captureInput(_ audio: AVAudioSession) -> AudioCaptureContext.Input {
            guard let input = audio.currentRoute.inputs.first else { return .unknown }
            switch input.portType {
            case .builtInMic: return .builtInMicrophone
            case .headsetMic, .bluetoothHFP: return .headset
            default: return .external
            }
        }

        /// Generic standalone PCM before capture; refuses to replace another native operation.
        public func playClip(_ pcm: PlaybackPCM, onStarted: (@MainActor () -> Void)? = nil) async throws {
            do {
                try Task.checkCancellation()
                guard captureToken == nil, playbackToken == nil else { throw AudioIOError.busy }
                guard !pcm.samples.isEmpty, pcm.samples.count <= 262_144, pcm.samples.allSatisfy(\.isFinite),
                    (8000...192000).contains(pcm.sampleRate)
                else { throw AudioIOError.invalidFormat }
                try claim()
                let session = AVAudioSession.sharedInstance()

                func releaseClip() async throws {
                    // A replacement stream owns its own graph/session, even after this clip was cancelled.
                    guard playbackToken == nil else { return }
                    await playback.stop(nil)
                    guard playbackToken == nil else { return }
                    if captureToken == nil {
                        do { try session.setActive(false, options: .notifyOthersOnDeactivation) } catch {
                            platformAdmission?.report("audio", "cleanup", error)
                            cleanupFailure = error
                            throw error
                        }
                        ownsSession = false
                        release()
                    }
                }
                var sent = false
                do {
                    try await playStream(control: nil, onStarted: onStarted) {
                        guard !sent else { return nil }
                        sent = true
                        return pcm
                    }
                } catch {
                    let primary = error
                    do { try await releaseClip() } catch {
                        throw AudioIOCleanupError(primary: primary, cleanup: error)
                    }
                    throw primary
                }
                try await releaseClip()
            } catch {
                platformAdmission?.report("audio", "playClip", error)
                throw error
            }
        }

        /// At most three PCM buffers scheduled; wait for hardware capacity, not each individual packet.
        public func playStream(
            control: AudioPlaybackControl?, onStarted: (@MainActor () -> Void)?,
            next: @escaping @MainActor () async throws -> PlaybackPCM?
        ) async throws {
            do {
                try claim()
                try Task.checkCancellation()
                guard playbackToken == nil else { throw AudioIOError.busy }
                let token = UUID().uuidString
                playbackToken = token
                playbackControl = control
                playbackFailure = nil
                var adjustments: Task<Void, Never>?
                do {
                    await playbackCleanup?.value
                    playbackCleanup = nil
                    await captureStopOperation?.value
                    if let cleanupFailure { throw cleanupFailure }
                    try checkPlayback(token)
                    try await playback.begin(token, configureSession: captureToken == nil)
                    try checkPlayback(token)
                    adjustments = control.map { observePlaybackControl($0, token: token) }
                    try await withTaskCancellationHandler {
                        var streamRate: Int?
                        var started = false
                        while true {
                            if scheduled.count >= 3 {
                                try await withCheckedThrowingContinuation { spaceWaiter = $0 }
                            }
                            try checkPlayback(token)
                            guard let pcm = try await next() else { break }
                            try checkPlayback(token)
                            guard streamRate == nil || streamRate == pcm.sampleRate else {
                                throw AudioIOError.invalidFormat
                            }
                            streamRate = pcm.sampleRate
                            let playing = try await schedule(pcm, token: token, control: control)
                            try checkPlayback(token)
                            if playing, !scheduled.isEmpty { recordPlaybackStarted() }
                            if !started {
                                started = true
                                onStarted?()
                            }
                        }
                        if !scheduled.isEmpty {
                            try await withCheckedThrowingContinuation { playbackWaiter = $0 }
                        }
                        try checkPlayback(token)
                    } onCancel: {
                        Task { @MainActor [weak self] in self?.failPlayback(token: token, error: CancellationError()) }
                    }
                    adjustments?.cancel()
                    await adjustments?.value
                    try checkPlayback(token)
                    recordPlaybackEnded()
                    await playback.finish(token)
                    try checkPlayback(token)
                    playbackToken = nil
                    playbackControl = nil
                    telemetry.value.withLock { $0.samples.removeAll() }
                } catch {
                    failPlayback(token: token, error: error)
                    adjustments?.cancel()
                    await adjustments?.value
                    let cleanup = playbackCleanup
                    await cleanup?.value
                    throw error
                }
            } catch {
                platformAdmission?.report("audio", "playStream", error)
                throw error
            }
        }
        private func checkPlayback(_ token: String) throws {
            do {
                try Task.checkCancellation()
                if let playbackFailure { throw playbackFailure }
                guard playbackToken == token else { throw CancellationError() }
            } catch {
                platformAdmission?.report("audio", "checkPlayback", error)
                throw error
            }
        }
        private func observePlaybackControl(_ control: AudioPlaybackControl, token: String) -> Task<Void, Never> {
            Task { [weak self] in
                for await _ in control.changes {
                    guard let self, !Task.isCancelled, self.playbackToken == token else { return }
                    if let failure = control.failure {
                        self.failPlayback(token: token, error: failure)
                        return
                    }
                    let playing = await self.playback.adjustPlayback(
                        token: token, control: control, hasAudio: !self.scheduled.isEmpty,
                        onPaused: self.playbackPausedCallback(token: token))
                    guard !Task.isCancelled, self.playbackToken == token else { return }
                    if playing, !self.scheduled.isEmpty { self.recordPlaybackStarted() }
                }
            }
        }
        private func playbackPausedCallback(token: String?) -> @Sendable () -> Void {
            { [weak self] in
                Task { @MainActor in
                    guard let self, let token, self.playbackToken == token, self.playbackControl?.adjustment == .paused
                    else {
                        return
                    }
                    self.recordPlaybackEnded()
                }
            }
        }
        private func schedule(_ pcm: PlaybackPCM, token: String, control: AudioPlaybackControl?) async throws -> Bool {

            let id = UUID().uuidString
            scheduled.insert(id)
            do {
                return try await playback.schedule(
                    pcm, token: token, control: control, onPaused: playbackPausedCallback(token: token)
                ) { @Sendable [weak self] in
                    Task { @MainActor in self?.played(id, token: token) }
                }
            } catch {
                scheduled.remove(id)
                platformAdmission?.report("audio", "schedule", error)
                throw error
            }
        }
        private func played(_ id: String, token: String) {
            guard playbackToken == token, scheduled.remove(id) != nil else { return }
            let space = spaceWaiter
            spaceWaiter = nil
            space?.resume()
            if scheduled.isEmpty {
                recordPlaybackEnded()
                let drained = playbackWaiter
                playbackWaiter = nil
                drained?.resume()
            }
        }
        private func cancelPlayback(token: String) { failPlayback(token: token, error: CancellationError()) }
        private func failPlayback(token: String, error: any Error) {
            guard playbackToken == token else { return }
            playbackFailure = error
            recordPlaybackEnded()
            playbackToken = nil
            playbackControl = nil
            let previous = playbackCleanup
            playbackCleanup = Task { [playback] in
                await previous?.value
                await playback.stop(token)
            }
            scheduled.removeAll()
            let drained = playbackWaiter
            let space = spaceWaiter
            playbackWaiter = nil
            spaceWaiter = nil
            drained?.resume(throwing: error)
            space?.resume(throwing: error)
            telemetry.value.withLock { $0.samples.removeAll() }
        }
        public func stopPlayback() {

            if let token = playbackToken {
                cancelPlayback(token: token)
            } else if playbackCleanup == nil {
                playbackCleanup = Task { [playback] in await playback.stop(nil) }
            }
        }
        public func waitForPlaybackStop() async {
            let cleanup = playbackCleanup
            await cleanup?.value
        }
        public func stopCapture() async {
            if let captureStopOperation { return await captureStopOperation.value }
            guard captureToken != nil else { return }
            let operation = Task { await self.performCaptureStop() }
            captureStopOperation = operation
            await operation.value
            captureStopOperation = nil
        }
        private func performCaptureStop() async {
            captureToken = nil
            captureSource?.finish()
            captureSource = nil
            captureReadiness?.resolve(.failure(CancellationError()))
            captureReadiness = nil
            let backend = spatialCapture
            spatialCapture = nil
            await backend?.stop()
            let token = playbackToken
            do {
                try await playback.stopCapture(
                    keepPlayback: stopOperation == nil, control: playbackControl,
                    onPaused: playbackPausedCallback(token: token))
            } catch {
                cleanupFailure = error
                platformAdmission?.report("audio", "stopCapture", error)
                if let token { failPlayback(token: token, error: error) }
            }
        }
        public func stop() async {
            if let stopOperation { return await stopOperation.value }
            let task = Task { await self.performStop() }
            stopOperation = task
            await task.value
            stopOperation = nil
        }
        private func performStop() async {
            stopPlayback()
            let owned = ownsSession
            let tasks = eventTasks
            eventTasks.removeAll()
            for task in tasks { task.cancel() }
            for task in tasks { await task.value }
            if !tasks.isEmpty { deviceEvents.finish() }
            defer {
                if owned { release() }
                ownsSession = false
            }

            await stopCapture()
            stopPlayback()
            await playbackCleanup?.value
            playbackCleanup = nil
            await playback.reset()
            if owned {
                do { try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) } catch
                {
                    platformAdmission?.report("audio", "cleanup", error)
                    cleanupFailure = error
                }
            }
        }
    }
#endif
