import AgentCore
import CallRuntime
import ExecutionRuntime
import Foundation
import FunctionContracts
import Gateway
import PlatformKit
import StorageCore
import Testing

@testable import Actions
@testable import Agents

private func pose(
    noseX: Float, noseY: Float, noseConfidence: Float = 0.9, others: Float = 50,
    sequence: UInt64, timestamp: TimeInterval, people: Int = 1
) throws -> PoseObservation {
    let joints = (0..<17).map { index in
        PoseObservation.Joint(
            x: index == 0 ? noseX : others, y: index == 0 ? noseY : others,
            confidence: index == 0 ? noseConfidence : 0.9)
    }
    return try PoseObservation(
        width: 100, height: 100, sequence: sequence, timestamp: timestamp, rotation: 1,
        people: Array(repeating: joints, count: people))
}

private func observation(_ pose: PoseObservation, session: String) -> AgentInput {
    let payload = InputPayload.observation(.pose(pose))
    return AgentInput(
        id: UUID().uuidString,
        sessionID: session, payload: payload,
        metadata: InputMetadata(
            payload: payload, source: "visionPerception", sequence: pose.sequence, rootID: UUID().uuidString,
            topic: "perception.vision.pose")
    )
}

private func armTargets(in frame: [UInt8]) throws -> [Int] {
    var decoder = NexArmDecoder()
    try decoder.append(frame)
    let decoded = try decoder.next()
    let packet = try #require(decoded)
    #expect(packet.isSynchronousPositionWrite)
    #expect(packet.payload.count == 42)
    let ids = (0..<5).map { packet.payload[2 + $0 * 8] }
    #expect(ids == [1, 2, 3, 4, 5])
    return (0..<5).map { Int(packet.payload[4 + $0 * 8]) | Int(packet.payload[5 + $0 * 8]) << 8 }
}

private func armSpeeds(in frame: [UInt8]) throws -> [Int] {
    var decoder = NexArmDecoder()
    try decoder.append(frame)
    let decoded = try decoder.next()
    let packet = try #require(decoded)
    return (0..<5).map { Int(packet.payload[8 + $0 * 8]) | Int(packet.payload[9 + $0 * 8]) << 8 }
}

@Test(.actionCatalog) func aimFrameAddressesFiveArmMotorsAtHome() throws {
    let frame = try NexArmJointCommand.frame(positions: NexArmJointCommand.armHome)
    #expect(try armTargets(in: frame) == [2047, 2087, 1984, 2045, 2048])
    #expect(throws: NexArmControlError.invalidPosition) {
        try NexArmJointCommand.frame(positions: NexArmJointCommand.armHome + [1122])
    }
}

@Test(.actionCatalog) func followUpStepUsesItsOwnDistanceForSpeed() throws {
    let home = NexArmJointCommand.armHome
    var previous = home
    previous[0] = home[0] - 200
    var positions = previous
    positions[0] -= 10
    let packet = try NexArmJointCommand.packet(positions: positions, previous: previous)
    let speeds = try armSpeeds(in: packet.bytes)
    #expect(speeds[0] == 63)
    #expect(speeds[1] == 1)
    #expect(speeds[2] == 1)
    #expect(speeds[3] == 1)
    #expect(speeds[4] == 1)
}

@Test(.actionCatalog) func leftAndHighTargetsMoveOnlyPanAndWrist() throws {
    let home = NexArmJointCommand.armHome
    let left = try NexArmJointCommand.positions(base: -0.32, pitch: 0)
    #expect(left[0] < home[0])
    #expect(left[1] == home[1])
    #expect(left[2] == home[2])
    #expect(left[3] == home[3])
    #expect(left[4] == home[4])
    let high = try NexArmJointCommand.positions(base: 0, pitch: -0.32)
    #expect(high[3] < home[3])
    #expect(throws: NexArmControlError.invalidAngle) { try NexArmJointCommand.positions(base: .nan, pitch: 0) }
}

@Test(.actionCatalog) func lookingDownExtendsTheArmAndTheElbowKeepsTheForearmLevel() throws {
    let home = NexArmJointCommand.armHome
    let level = NexArmJointCommand.forearmLevelSum
    #expect(level == 4071)
    let shallow = try NexArmJointCommand.positions(base: 0, pitch: 0.2)
    #expect(shallow[1] == home[1] && shallow[2] == home[2])
    let up = try NexArmJointCommand.positions(base: 0, pitch: -0.7)
    #expect(up[1] == home[1] && up[2] == home[2])
    var previous = home[1]
    for pitch in [0.3, 0.4, 0.5, 0.6] {
        let joints = try NexArmJointCommand.positions(base: 0, pitch: pitch)
        #expect(joints[1] < previous)
        #expect(joints[1] + joints[2] == level)
        #expect(joints[4] == home[4])
        previous = joints[1]
    }
    let low = try NexArmJointCommand.positions(base: 0, pitch: 0.7)
    #expect(low[1] == NexArmJointCommand.reachLiftMinimum)
    #expect(low[1] + low[2] == level)
    _ = try NexArmJointCommand.packet(positions: low)
}

@Test(.actionCatalog) func forearmLevelerLeadsOnlyWhileTheArmExtends() {
    var leveler = NexArmForearmLeveler()
    let home = NexArmJointCommand.armHome
    #expect(leveler.elbow(forLift: home[1]) == home[2])
    #expect(leveler.elbow(forLift: home[1] - 100) == home[2] + 100 + NexArmForearmLeveler.lead)
    #expect(leveler.elbow(forLift: home[1] - 103) == home[2] + 103 + NexArmForearmLeveler.lead)
    #expect(leveler.elbow(forLift: home[1] - 50) == home[2] + 50)
}

@Test(.actionCatalog) func visualTrackingDoesNotSubscribeToItsOwnPose() throws {
    let policy = try CommunicationPolicy(
        contracts: AgentContracts.communication,
        configurations: AgentConfigurations.all())
    let input = observation(
        try pose(noseX: 50, noseY: 50, sequence: 1, timestamp: 0), session: UUID().uuidString)
    #expect(!policy.destinations(for: input).contains(.visionPerception))
}

extension LiveRuntimeTests {
    @Test(.actionCatalog) func aimActionRejectsANonFiniteAngleBeforeSend() async throws {
        let input = AgentInput(
            id: UUID().uuidString, sessionID: UUID().uuidString, payload: .text("test"))
        let call = NodeInvocation(
            id: UUID().uuidString, fixturePath: "NexArm.aim", arguments: ["base": "nan", "pitch": "0"])
        let envelope = OutputEnvelope(
            source: .visionPerception, context: input.context, output: .nodeRequest(call), taskScope: input.taskScope)
        await #expect(throws: NexArmActions.AimError.invalidAngle) {
            try await NexArmActionApp(
                tracking: NexArmTracking(send: { _, _, _ in
                    Issue.record("Invalid angle was sent")
                })
            ).aim(
                invocation: FunctionInvocation(
                    call: NodeInvocation(id: UUID().uuidString, fixturePath: call.path, arguments: call.arguments),
                    context: ActionExecutionContext(
                        source: envelope.source.rawValue, sessionID: envelope.sessionID, inputID: envelope.inputID))
            )
        }
    }
}

private actor AimLink: NexArmWritableLink {
    private var failWrite = false
    func setWriteFailure(_ value: Bool) { failWrite = value }
    private(set) var exchanges = 0
    private(set) var writes: [NexArmPacket] = []
    func exchange(_ packet: NexArmPacket, replyID: UInt8, replyCommand: UInt8, replyCount: Int) async throws
        -> NexArmPacket
    {
        exchanges += 1
        guard packet.command == 11, replyCommand == 11, replyCount == 24 else { throw NexArmError.invalidPacket }
        var payload = [UInt8](repeating: 0, count: 24)
        for (index, value) in [200, -1, 197, -10, 0, -81].enumerated() {
            let bits = UInt16(bitPattern: Int16(value))
            payload[index * 2] = UInt8(truncatingIfNeeded: bits)
            payload[index * 2 + 1] = UInt8(truncatingIfNeeded: bits >> 8)
        }
        for (index, value) in [2050, 2088, 1196, 1248, 2051, 1122].enumerated() {
            payload[12 + index * 2] = UInt8(value & 255)
            payload[13 + index * 2] = UInt8(value >> 8)
        }
        return try NexArmPacket(id: 255, command: 11, payload: payload)
    }
    func write(_ packet: NexArmPacket) throws {
        writes.append(packet)
        if failWrite { throw NexArmError.disconnected }
    }
    func close() {}
}

extension LiveRuntimeTests {
    @Test(.actionCatalog) func controllerAimWritesFiveAxesAfterVerification() async throws {
        let link = AimLink()
        let controller = NexArmActionController(link: link, compatibilityPolicy: .nexArmBLEProtocol)
        await #expect(throws: NexArmExecutionError.firmwareUnavailable) {
            try await controller.aim(base: 0, pitch: 0)
        }
        #expect(await link.writes.isEmpty)
        #expect(try await controller.verifyCompatibility() == .poseProtocol)
        let reads = await link.exchanges
        try await controller.aim(base: -0.32, pitch: 0)
        let writes = await link.writes
        let packet = try #require(writes.first)
        #expect(try armTargets(in: packet.bytes) == NexArmJointCommand.positions(base: -0.32, pitch: 0))
        #expect(await link.exchanges == reads)
    }
}

extension LiveRuntimeTests {
    @Test(.actionCatalog) func trackingWriteFailureRequiresExplicitRecoveryAndNeverReplays() async throws {
        let link = AimLink()
        let controller = NexArmActionController(link: link, compatibilityPolicy: .nexArmBLEProtocol)
        _ = try await controller.verifyCompatibility()
        await link.setWriteFailure(true)
        await #expect(throws: NexArmActionError.uncertainMotion) { try await controller.aim(base: 0, pitch: 0) }
        await link.setWriteFailure(false)
        await #expect(throws: NexArmActionError.uncertainMotion) { try await controller.aim(base: 0.1, pitch: 0) }
        #expect(await link.writes.count == 1)
        _ = try await controller.recoverState()
        #expect(await link.writes.count == 1)
        try await controller.aim(base: 0.1, pitch: 0)
        #expect(await link.writes.count == 2)
    }
}

extension LiveRuntimeTests {
    @Test(.actionCatalog) func robotAimPublishesIntentWithoutHoldingTheWorkersMotorFence() async throws {
        let module = NexArmTrackingModule { _, _, _ in }
        let registry = try DirectFixture(modules: [module])
        let resources = await registry.resources(for: "NexArm.aim")
        #expect(resources.isEmpty)
    }
}

extension LiveRuntimeTests {
    @Test(.actionCatalog) func controllerTrackingSpeedUsesPreviousAcceptedTarget() async throws {
        let link = AimLink()
        let controller = NexArmActionController(link: link, compatibilityPolicy: .nexArmBLEProtocol)
        _ = try await controller.verifyCompatibility()
        try await controller.aim(base: -0.32, pitch: 0)
        try await controller.aim(base: -0.33, pitch: 0)
        let packets = await link.writes
        let prior = try armTargets(in: packets[0].bytes)
        let target = try armTargets(in: packets[1].bytes)
        let speeds = try armSpeeds(in: packets[1].bytes)
        #expect(speeds[0] == Int(ceil(Double(abs(target[0] - prior[0])) * 1250 / 200)))
        #expect(speeds[0] < 100)
        #expect(speeds.dropFirst().allSatisfy { $0 == 1 })
    }
}

@Test func aimCommandSendsMotorsOneAndFourOncePerAdmittedTarget() throws {
    var command = NexArmAimCommand()
    let start = ContinuousClock.now
    #expect(throws: NexArmExecutionError.invalidArguments) {
        try command.propose(base: 2100, pitch: 2100, at: start)
    }
    #expect(throws: NexArmExecutionError.invalidArguments) { try command.seed(base: 1, pitch: 2045) }
    try command.seed(base: 2047, pitch: 2045)
    #expect(try command.propose(base: 2049, pitch: 2045, at: start) == nil)
    let first = try #require(try command.propose(base: 2067, pitch: 2045, at: start))
    #expect(first.baseGoal == 2067 && first.pitchGoal == 2045)
    #expect(first.packet.isSynchronousPositionWrite)
    let addressed = try #require(first.packet.motorTargets)
    #expect(Set(addressed.keys) == Set([1, 4]))
    #expect(try registeredSpeed(first.packet, motor: 1) == 220)
    #expect(try registeredSpeed(first.packet, motor: 4) == 10)
    let retried = try #require(
        try command.propose(base: 2067, pitch: 2045, at: start.advanced(by: .milliseconds(30))))
    #expect(retried == first)
    command.accept(first)
    #expect(try command.propose(base: 2069, pitch: 2045, at: start.advanced(by: .milliseconds(200))) == nil)
    let led = try #require(try command.propose(base: 2097, pitch: 2045, at: start.advanced(by: .milliseconds(200))))
    #expect((2126...2127).contains(led.baseGoal) && led.pitchGoal == 2045)
    #expect(try registeredSpeed(led.packet, motor: 1) == 600)
    command.accept(first)
    let stillPending = try #require(
        try command.propose(base: 2097, pitch: 2045, at: start.advanced(by: .milliseconds(200))))
    #expect(stillPending == led)
    command.accept(led)
    #expect(try command.propose(base: 2097, pitch: 2045, at: start.advanced(by: .milliseconds(250))) == nil)
    let capped = try #require(try command.propose(base: 2547, pitch: 2045, at: start.advanced(by: .milliseconds(400))))
    #expect(try registeredSpeed(capped.packet, motor: 1) == 600)
}

@Test func aimCommandReplacesUnadmittedTargetAndResetDropsOldGoals() throws {
    var command = NexArmAimCommand()
    let start = ContinuousClock.now
    try command.seed(base: 2047, pitch: 2045)
    let superseded = try #require(try command.propose(base: 2147, pitch: 2045, at: start))
    let latest = try #require(
        try command.propose(base: 1947, pitch: 2085, at: start.advanced(by: .milliseconds(200))))
    // A delayed acknowledgment for the replaced target must not discard the latest proposal.
    command.accept(superseded)
    #expect(try command.propose(base: 1947, pitch: 2085, at: start.advanced(by: .milliseconds(230))) == latest)
    command.accept(latest)
    #expect(try command.propose(base: 1947, pitch: 2085, at: start.advanced(by: .milliseconds(260))) == nil)
    command.reset()
    #expect(throws: NexArmExecutionError.invalidArguments) {
        try command.propose(base: 1947, pitch: 2085, at: start.advanced(by: .seconds(1)))
    }
    try command.seed(base: 2047, pitch: 2045)
    let restarted = try #require(
        try command.propose(base: 1947, pitch: 2085, at: start.advanced(by: .seconds(1))))
    #expect(restarted.baseGoal == 1947 && restarted.pitchGoal == 2085)
}

@Test func trackingCommandLevelsTheForearmOnceThenAimsWithMotorsOneAndFour() throws {
    var command = NexArmAimCommand()
    let start = ContinuousClock.now
    try command.seed(base: 2047, pitch: 2045)
    let levelOnly = try #require(try command.command(base: 2048, pitch: 2045, at: start))
    let levelTargets = try #require(levelOnly.packet.motorTargets)
    #expect(levelOnly.levelsForearm)
    #expect(Set(levelTargets.keys) == Set([2, 3]))
    #expect(levelTargets[2] == NexArmJointCommand.armHome[1])
    #expect(levelTargets[3] == NexArmJointCommand.armHome[2])
    let first = try #require(try command.command(base: 2200, pitch: 2100, at: start))
    let firstTargets = try #require(first.packet.motorTargets)
    #expect(first.levelsForearm)
    #expect(Set(firstTargets.keys) == Set([1, 2, 3, 4]))
    #expect(firstTargets[2] == 2087 && firstTargets[3] == 1984)
    #expect(firstTargets[1] == 2200 && firstTargets[4] == 2100)
    command.accept(first)
    let later = try #require(
        try command.command(base: 2300, pitch: 2100, at: start.advanced(by: .milliseconds(200))))
    let laterTargets = try #require(later.packet.motorTargets)
    #expect(!later.levelsForearm)
    #expect(Set(laterTargets.keys) == Set([1, 4]))
}

@Test func trackingLevelPreparationRetriesUntilAdmissionAndResetsWithControl() throws {
    var command = NexArmAimCommand()
    let start = ContinuousClock.now
    try command.seed(base: 2047, pitch: 2045)
    let first = try #require(try command.command(base: 2047, pitch: 2045, at: start))
    let retry = try #require(
        try command.command(base: 2047, pitch: 2045, at: start.advanced(by: .milliseconds(30))))
    #expect(retry == first && retry.levelsForearm)
    #expect(try registeredSpeed(first.packet, motor: 2) == 400)
    #expect(try registeredSpeed(first.packet, motor: 3) == 400)
    command.accept(retry)
    #expect(try command.command(base: 2047, pitch: 2045, at: start.advanced(by: .milliseconds(60))) == nil)
    let pan = try #require(
        try command.command(base: 2100, pitch: 2045, at: start.advanced(by: .milliseconds(90))))
    #expect(!pan.levelsForearm)
    #expect(Set(try #require(pan.packet.motorTargets).keys) == Set([1, 4]))
    command.accept(pan)
    command.reset()
    #expect(throws: NexArmExecutionError.invalidArguments) {
        try command.command(base: 2100, pitch: 2045, at: start.advanced(by: .seconds(1)))
    }
    try command.seed(base: 2100, pitch: 2045)
    let restarted = try #require(
        try command.command(base: 2100, pitch: 2045, at: start.advanced(by: .seconds(1))))
    #expect(restarted.levelsForearm)
    #expect(Set(try #require(restarted.packet.motorTargets).keys) == Set([2, 3]))
}

private func registeredSpeed(_ packet: NexArmPacket, motor: Int) throws -> Int {
    let payload = packet.payload
    let start = try #require(stride(from: 2, to: payload.count, by: 8).first { payload[$0] == UInt8(motor) })
    return Int(payload[start + 6]) | Int(payload[start + 7]) << 8
}

@Test func personFollowingUsesVisibleJointsOfTheFirstDetectedPerson() throws {
    let visible = try pose(noseX: 5, noseY: 10, noseConfidence: 0, others: 80, sequence: 1, timestamp: 1)
    let other = try pose(noseX: 95, noseY: 50, sequence: 1, timestamp: 1)
    let first = try #require(visible.people.first)
    let point = try #require(PoseTrackingPolicy.aimPoint(first, width: 100, height: 100))
    #expect(point.x == 80 && point.y == 80)
    var policy = PoseTrackingPolicy()
    let combined = try PoseObservation(
        width: 100, height: 100, sequence: 1, timestamp: 1,
        rotation: 1, people: [first] + other.people)
    let proposed = policy.nextAim(combined)
    let target = try #require(proposed)
    #expect(target.base > 0 && target.pitch > 0)
    let empty = try pose(noseX: 0, noseY: 0, sequence: 2, timestamp: 2, people: 0)
    #expect(policy.nextAim(empty) == nil)
}

@Test func personTrackingRunsAtTwentyHertzWithoutBacklogOrStallCatchUp() throws {
    var policy = PoseTrackingPolicy()
    var times: [Double] = []
    var last = (base: 0.0, pitch: 0.0)
    // A much faster source cannot create an unbounded stream of aim publications.
    for tick in 0..<1000 {
        let timestamp = Double(tick) / 1000
        if let aim = policy.nextAim(try pose(noseX: 90, noseY: 50, sequence: UInt64(tick + 1), timestamp: timestamp)) {
            policy.commit(base: aim.base, pitch: aim.pitch, timestamp: timestamp)
            times.append(timestamp)
            last = aim
        }
    }
    #expect(times.count == 20)
    #expect(zip(times, times.dropFirst()).allSatisfy { $1 - $0 >= 0.05 - 1e-9 })
    #expect(policy.nextAim(try pose(noseX: 10, noseY: 50, sequence: 1001, timestamp: 0.5)) == nil)
    let resumed = try #require(policy.nextAim(try pose(noseX: 90, noseY: 50, sequence: 1002, timestamp: 10)))
    #expect(abs(resumed.base - last.base - 0.36 * 1.15 * 0.2) < 1e-8)
    policy.commit(base: resumed.base, pitch: resumed.pitch, timestamp: 10)
    #expect(policy.nextAim(try pose(noseX: 90, noseY: 50, sequence: 1003, timestamp: 10)) == nil)
    #expect(policy.nextAim(try pose(noseX: 50, noseY: 50, sequence: 1004, timestamp: 10.05)) == nil)
}

@Test func personTrackingRateAndFilterDependOnTimeInsteadOfFrameCount() throws {
    func result(hz: Int, changeError: Bool) throws -> Double {
        var policy = PoseTrackingPolicy()
        var final = 0.0
        for tick in 0...hz {
            let timestamp = Double(tick) / Double(hz)
            let x: Float = changeError && tick > 0 ? 70 : 90
            if let aim = policy.nextAim(try pose(noseX: x, noseY: 50, sequence: UInt64(tick + 1), timestamp: timestamp))
            {
                policy.commit(base: aim.base, pitch: aim.pitch, timestamp: timestamp)
                final = aim.base
            }
        }
        return final
    }
    // More publications must not multiply travel rate; a faster inference source does not accelerate filtering.
    #expect(abs(try result(hz: 5, changeError: false) - result(hz: 20, changeError: false)) < 1e-8)
    #expect(abs(try result(hz: 20, changeError: true) - result(hz: 100, changeError: true)) < 1e-8)
}

@Test func unadmittedAimCannotReverseTheLatestTargetOrInventVelocity() throws {
    var command = NexArmAimCommand()
    let start = ContinuousClock.now
    try command.seed(base: 2047, pitch: 2045)
    let first = try #require(try command.propose(base: 2067, pitch: 2045, at: start))
    command.accept(first)
    let blocked = try #require(try command.propose(base: 2147, pitch: 2045, at: start + .milliseconds(50)))
    let latest = try #require(try command.propose(base: 2077, pitch: 2045, at: start + .milliseconds(100)))
    #expect(latest.baseGoal == 2087)
    #expect(try registeredSpeed(latest.packet, motor: 1) == 440)
    command.accept(blocked)
    #expect(try command.propose(base: 2077, pitch: 2045, at: start + .milliseconds(150)) == latest)
    command.accept(latest)
    let resumed = try #require(try command.propose(base: 2107, pitch: 2045, at: start + .seconds(1)))
    #expect(resumed.baseGoal == 2107)
}

@Test func finePositionUpdatesKeepTravelSpeedAtHigherFrequency() throws {
    func speed(interval: Int, step: Int) throws -> Int {
        var command = NexArmAimCommand()
        let start = ContinuousClock.now
        try command.seed(base: 2047, pitch: 2045)
        for index in 1...3 {
            let proposal = try #require(
                try command.propose(
                    base: 2047 + step * index, pitch: 2045, at: start + .milliseconds(interval * index)))
            command.accept(proposal)
            if index == 3 { return try registeredSpeed(proposal.packet, motor: 1) }
        }
        return 0
    }
    // Same 60 counts/s trajectory at 5 Hz and 20 Hz; 3-count steps are now sent.
    #expect(try speed(interval: 200, step: 12) == 132)
    #expect(try speed(interval: 50, step: 3) == 132)
}

@Test func deviceConstraintsRejectIllegalMotionOptionsAndTrackingSpeed() throws {
    for speed in [NexArmDeviceLimits.speed.lowerBound - 1, NexArmDeviceLimits.speed.upperBound + 1] {
        #expect(throws: NexArmError.invalidMotion) { try NexArmMotorOptions(speed: speed) }
    }
    for acceleration in [
        NexArmDeviceLimits.acceleration.lowerBound - 1, NexArmDeviceLimits.acceleration.upperBound + 1,
    ] {
        #expect(throws: NexArmError.invalidMotion) { try NexArmMotorOptions(acceleration: acceleration) }
    }
    var command = NexArmAimCommand(parameters: .init(maximumSpeed: NexArmDeviceLimits.livePositionMaximumSpeed + 1))
    try command.seed(base: 2047, pitch: 2045)
    #expect(throws: NexArmExecutionError.invalidArguments) { try command.propose(base: 2100, pitch: 2045, at: .now) }
}

@Test func trackingPositionGoalsRespectBothAxisLimitsAndDirection() throws {
    let baseLimits = NexArmMotorCommands.positionLimits[0]
    let pitchLimits = NexArmMotorCommands.positionLimits[3]
    for sign in [-1, 1] {
        var command = NexArmAimCommand()
        let start = ContinuousClock.now
        try command.seed(base: 2048, pitch: 2048)
        let first = try #require(try command.propose(base: 2048 + sign * 100, pitch: 2048 + sign * 100, at: start))
        #expect(first.baseGoal == 2048 + sign * 100 && first.pitchGoal == 2048 + sign * 100)
        command.accept(first)
        let base = sign > 0 ? baseLimits.upperBound : baseLimits.lowerBound
        let pitch = sign > 0 ? pitchLimits.upperBound : pitchLimits.lowerBound
        let edge = try #require(
            try command.propose(base: base, pitch: pitch, at: start.advanced(by: .milliseconds(200))))
        #expect(edge.baseGoal == base && edge.pitchGoal == pitch)
        #expect(edge.packet.isLiveControl && edge.packet.isObservedControl)
        try edge.packet.validateMotorWrite()
        #expect(throws: NexArmExecutionError.invalidArguments) {
            try command.command(base: base + sign, pitch: pitch, at: start.advanced(by: .milliseconds(400)))
        }
    }
}

@Test func nativeMotorWritesRejectSpeedModesTorqueAndOutOfRangePositions() throws {
    for motor in 1...6 {
        let limits = NexArmMotorCommands.positionLimits[motor - 1]
        for target in [limits.lowerBound, limits.upperBound] {
            let packet = try NexArmMotorCommands.move(motor: motor, target: target, options: .init())
            try packet.validateMotorWrite()
            #expect(packet.isLiveControl && packet.isObservedControl)
        }
        for target in [limits.lowerBound - 1, limits.upperBound + 1] {
            let packet = try NexArmPacket(
                id: UInt8(motor), command: 3,
                payload: [41, 30, UInt8(target & 255), UInt8(target >> 8), 0, 0, 100, 0])
            #expect(!packet.isLiveControl && !packet.isObservedControl)
            #expect(throws: NexArmError.invalidPacket) { try packet.validateMotorWrite() }
        }
        let payloads: [[UInt8]] = [[33, 0], [33, 1], [33, 2], [40, 0], [40, 1], [46, 0, 0], [46, 100, 128]]
        for payload in payloads {
            let packet = try NexArmPacket(id: UInt8(motor), command: 3, payload: payload)
            #expect(!packet.isLiveControl && !packet.isObservedControl)
            #expect(throws: NexArmError.invalidPacket) { try packet.validateMotorWrite() }
        }
    }
    let speed = try NexArmPacket(id: 254, command: 131, payload: [46, 2, 1, 100, 0, 4, 100, 128])
    #expect(!speed.isLiveControl && !speed.isObservedControl)
    #expect(throws: NexArmError.invalidPacket) { try speed.validateMotorWrite() }
    try NexArmPacket(command: 11).validateMotorWrite()
}
