import Foundation
import Observation

enum ThermalLevel: String, Sendable, CaseIterable, Equatable {
    case nominal
    case fair
    case serious
    case critical

    init(processInfoState: ProcessInfo.ThermalState) {
        switch processInfoState {
        case .nominal:
            self = .nominal
        case .fair:
            self = .fair
        case .serious:
            self = .serious
        case .critical:
            self = .critical
        @unknown default:
            self = .fair
        }
    }

    var displayLabel: String {
        switch self {
        case .nominal: "COOL"
        case .fair: "WARM"
        case .serious: "HOT"
        case .critical: "CRITICAL"
        }
    }
}

enum ThermalPolicy: Sendable {
    /// Scales a requested frame stack count down when device thermal pressure rises.
    static func recommendedFrameCount(requested: Int, thermalLevel: ThermalLevel) -> Int {
        let clampedRequest = max(1, requested)
        switch thermalLevel {
        case .nominal:
            return clampedRequest
        case .fair:
            return min(clampedRequest, max(1, Int(Double(clampedRequest) * 0.85)))
        case .serious:
            return min(clampedRequest, max(1, min(15, Int(Double(clampedRequest) * 0.5))))
        case .critical:
            return min(clampedRequest, 3)
        }
    }

    static func warningMessage(for thermalLevel: ThermalLevel) -> String? {
        switch thermalLevel {
        case .nominal, .fair:
            return nil
        case .serious:
            return "Device is warm — long stacks will be shortened to prevent throttling."
        case .critical:
            return "Device temperature is critical — allow iPhone to cool before stacking."
        }
    }
}

@Observable
@MainActor
final class ThermalMonitor {
    private(set) var level: ThermalLevel
    private let notificationBag = NotificationBag()

    init() {
        self.level = ThermalLevel(processInfoState: ProcessInfo.processInfo.thermalState)
        notificationBag.add(
            name: ProcessInfo.thermalStateDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            let updated = ThermalLevel(processInfoState: ProcessInfo.processInfo.thermalState)
            Task { @MainActor [weak self] in
                self?.level = updated
            }
        }
    }

    var warningMessage: String? {
        ThermalPolicy.warningMessage(for: level)
    }
}
