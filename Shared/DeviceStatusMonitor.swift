import Foundation
import Observation
import UIKit

@Observable
@MainActor
final class DeviceStatusMonitor {
    private(set) var batteryPercent: Int = 100
    private(set) var isCharging: Bool = false
    private(set) var availableStorageGB: Double = 0

    private let notificationBag = NotificationBag()

    init() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        refreshBattery()
        refreshStorage()

        notificationBag.add(
            name: UIDevice.batteryLevelDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshBattery()
            }
        }

        notificationBag.add(
            name: UIDevice.batteryStateDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshBattery()
            }
        }
    }

    func refreshBattery() {
        let level = UIDevice.current.batteryLevel
        batteryPercent = level >= 0 ? Int((level * 100).rounded()) : 100
        let state = UIDevice.current.batteryState
        isCharging = (state == .charging || state == .full)
    }

    func refreshStorage() {
        let homeURL = URL(fileURLWithPath: NSHomeDirectory())
        if let values = try? homeURL.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        ) {
            if let important = values.volumeAvailableCapacityForImportantUsage {
                availableStorageGB = Double(important) / 1_000_000_000.0
                return
            }
            if let standard = values.volumeAvailableCapacity {
                availableStorageGB = Double(standard) / 1_000_000_000.0
                return
            }
        }
        availableStorageGB = 0
    }

    var formattedStorage: String {
        if availableStorageGB >= 10 {
            return String(format: "%.0f GB", availableStorageGB)
        }
        return String(format: "%.1f GB", availableStorageGB)
    }
}
