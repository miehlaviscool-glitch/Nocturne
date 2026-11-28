import CoreMotion
import Foundation
import Observation

enum TripodStabilityState: String, Sendable, Equatable {
    case handheld = "HANDHELD"
    case stabilizing = "STEADYING"
    case tripodLocked = "TRIPOD"

    var isTripodStable: Bool {
        self == .tripodLocked
    }
}

struct MotionSample: Sendable, Equatable {
    let timestamp: TimeInterval
    let gravityX: Double
    let gravityY: Double
    let gravityZ: Double
    let pitchRadians: Double
    let rollRadians: Double
    let yawRadians: Double
    let rotationRateMagnitude: Double
    let userAccelerationMagnitude: Double
}

/// Pure-logic horizon angle and tripod stillness math (100% unit-testable offline).
enum HorizonMath: Sendable {
    /// Horizon roll offset in degrees [-180, 180] from gravity vector, avoiding zenith gimbal lock.
    static func rollDegrees(
        gravityX: Double,
        gravityY: Double,
        gravityZ: Double,
        interfaceRotationAngle: Double = 90
    ) -> Double {
        let planarMag = hypot(gravityX, gravityY)
        guard planarMag > 0.18 else {
            // Pointing nearly straight up/down (zenith/nadir); horizon roll is undefined.
            return 0
        }

        let rawDegrees = atan2(gravityX, -gravityY) * 180.0 / .pi
        let offset: Double
        switch Int(interfaceRotationAngle.rounded()) {
        case 0:
            offset = -90
        case 180:
            offset = 90
        case 270:
            offset = 180
        default:
            offset = 0
        }
        var adjusted = rawDegrees + offset
        while adjusted > 180 { adjusted -= 360 }
        while adjusted < -180 { adjusted += 360 }
        return adjusted
    }

    /// Approximate camera pointing altitude above the horizon in degrees [-90, +90].
    /// When phone is upright facing horizon, gravityZ ≈ 0 -> 0°; tilted up toward zenith, gravityZ ≈ +1 -> +90°.
    static func cameraAltitudeDegrees(gravityZ: Double) -> Double {
        let clamped = max(-1.0, min(1.0, gravityZ))
        return asin(clamped) * 180.0 / .pi
    }
}

struct TripodStabilityAnalyzer: Sendable {
    private var samples: [MotionSample] = []
    private let windowSeconds: TimeInterval
    private let requiredStillSeconds: TimeInterval
    private let maxStillRotationRadPerSec: Double
    private let maxStillAccelG: Double
    private var stillStartTimestamp: TimeInterval?

    init(
        windowSeconds: TimeInterval = 1.5,
        requiredStillSeconds: TimeInterval = 1.8,
        maxStillRotationRadPerSec: Double = 0.025,
        maxStillAccelG: Double = 0.02
    ) {
        self.windowSeconds = windowSeconds
        self.requiredStillSeconds = requiredStillSeconds
        self.maxStillRotationRadPerSec = maxStillRotationRadPerSec
        self.maxStillAccelG = maxStillAccelG
    }

    mutating func ingest(_ sample: MotionSample) -> TripodStabilityState {
        samples.append(sample)
        let cutoff = sample.timestamp - windowSeconds
        samples.removeAll { $0.timestamp < cutoff }

        guard samples.count >= 5 else {
            return .handheld
        }

        let count = Double(samples.count)
        let rmsRot = (samples.reduce(0.0) { $0 + $1.rotationRateMagnitude * $1.rotationRateMagnitude } / count).squareRoot()
        let rmsAcc = (samples.reduce(0.0) { $0 + $1.userAccelerationMagnitude * $1.userAccelerationMagnitude } / count).squareRoot()

        if rmsRot <= maxStillRotationRadPerSec && rmsAcc <= maxStillAccelG {
            if let start = stillStartTimestamp {
                if sample.timestamp - start >= requiredStillSeconds {
                    return .tripodLocked
                }
                return .stabilizing
            } else {
                stillStartTimestamp = sample.timestamp
                return .stabilizing
            }
        } else {
            stillStartTimestamp = nil
            return .handheld
        }
    }

    mutating func reset() {
        samples.removeAll()
        stillStartTimestamp = nil
    }
}

private final class MotionSensorController: @unchecked Sendable {
    private let manager = CMMotionManager()
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.nocturne.motion"
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .userInteractive
        return q
    }()

    func start(onSample: @escaping @Sendable (MotionSample) -> Void) {
        #if targetEnvironment(simulator)
        return
        #else
        guard manager.isDeviceMotionAvailable else { return }
        if manager.isDeviceMotionActive { return }
        manager.deviceMotionUpdateInterval = 1.0 / 20.0
        manager.startDeviceMotionUpdates(using: .xTrueNorthZVertical, to: queue) { motion, _ in
            guard let motion else { return }
            let rot = motion.rotationRate
            let acc = motion.userAcceleration
            let rotMag = (rot.x * rot.x + rot.y * rot.y + rot.z * rot.z).squareRoot()
            let accMag = (acc.x * acc.x + acc.y * acc.y + acc.z * acc.z).squareRoot()

            let sample = MotionSample(
                timestamp: motion.timestamp,
                gravityX: motion.gravity.x,
                gravityY: motion.gravity.y,
                gravityZ: motion.gravity.z,
                pitchRadians: motion.attitude.pitch,
                rollRadians: motion.attitude.roll,
                yawRadians: motion.attitude.yaw,
                rotationRateMagnitude: rotMag,
                userAccelerationMagnitude: accMag
            )
            onSample(sample)
        }
        #endif
    }

    func stop() {
        if manager.isDeviceMotionActive {
            manager.stopDeviceMotionUpdates()
        }
    }
}

@Observable
@MainActor
final class MotionStabilityMonitor {
    private(set) var rollDegrees: Double = 0
    private(set) var altitudeDegrees: Double = 0
    private(set) var isPointingNearZenith: Bool = false
    private(set) var tripodState: TripodStabilityState = .handheld
    private(set) var latestSample: MotionSample?

    var interfaceRotationAngle: Double = 90

    private let controller = MotionSensorController()
    private var analyzer = TripodStabilityAnalyzer()

    var isLevel: Bool {
        !isPointingNearZenith && abs(rollDegrees) <= 1.2
    }

    func start() {
        controller.start { [weak self] sample in
            Task { @MainActor [weak self] in
                self?.process(sample)
            }
        }
    }

    func stop() {
        controller.stop()
        analyzer.reset()
        tripodState = .handheld
    }

    private func process(_ sample: MotionSample) {
        latestSample = sample
        let planarMag = hypot(sample.gravityX, sample.gravityY)
        isPointingNearZenith = planarMag <= 0.18
        rollDegrees = HorizonMath.rollDegrees(
            gravityX: sample.gravityX,
            gravityY: sample.gravityY,
            gravityZ: sample.gravityZ,
            interfaceRotationAngle: interfaceRotationAngle
        )
        altitudeDegrees = HorizonMath.cameraAltitudeDegrees(gravityZ: sample.gravityZ)
        tripodState = analyzer.ingest(sample)
    }
}
