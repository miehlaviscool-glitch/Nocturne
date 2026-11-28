import Foundation

enum ParameterMode: String, Codable, Sendable, Equatable {
    case auto
    case manual
}

enum FocusControlMode: String, Codable, Sendable, Equatable {
    case auto
    case manual
    case infinityLock
}

enum CameraDeviceKind: String, Codable, Sendable, Equatable {
    case ultraWide
    case wide
    case telephoto
    case virtualMultiCam
}

enum CaptureOutputFormat: String, Codable, Sendable, CaseIterable, Identifiable {
    case heif
    case jpeg
    case bayerRAW
    case appleProRAW
    case rawPlusHEIF

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .heif: "HEIF"
        case .jpeg: "JPEG"
        case .bayerRAW: "RAW"
        case .appleProRAW: "ProRAW"
        case .rawPlusHEIF: "RAW+H"
        }
    }

    var displayName: String {
        switch self {
        case .heif: "HEIF (10-bit)"
        case .jpeg: "JPEG"
        case .bayerRAW: "Bayer RAW (DNG)"
        case .appleProRAW: "Apple ProRAW (DNG)"
        case .rawPlusHEIF: "RAW + HEIF"
        }
    }
}

enum SelfTimerOption: Int, Codable, Sendable, CaseIterable, Identifiable {
    case off = 0
    case twoSeconds = 2
    case fiveSeconds = 5
    case tenSeconds = 10

    var id: Int { rawValue }

    var label: String {
        self == .off ? "Off" : "\(rawValue)s"
    }
}

struct IntervalometerSettings: Codable, Sendable, Equatable {
    var isEnabled: Bool = false
    var intervalSeconds: Double = 5.0
    var totalShots: Int = 10 // 0 = unlimited until stopped

    var clampedInterval: Double {
        max(1.0, min(300.0, intervalSeconds))
    }
}

struct WhiteBalanceGainsValue: Sendable, Equatable {
    let red: Float
    let green: Float
    let blue: Float
}

enum WhiteBalanceMath: Sendable {
    static let minKelvin: Float = 2000
    static let maxKelvin: Float = 10000
    static let minTint: Float = -150
    static let maxTint: Float = 150

    static func clampKelvin(_ kelvin: Float) -> Float {
        max(minKelvin, min(maxKelvin, kelvin))
    }

    static func clampTint(_ tint: Float) -> Float {
        max(minTint, min(maxTint, tint))
    }

    /// Clamps RGB white balance gains into Apple's valid device range [1.0, maxGain].
    static func clampedGains(
        red: Float,
        green: Float,
        blue: Float,
        maxGain: Float
    ) -> WhiteBalanceGainsValue {
        let upper = max(1.0, maxGain)
        return WhiteBalanceGainsValue(
            red: max(1.0, min(upper, red.isFinite ? red : 1.0)),
            green: max(1.0, min(upper, green.isFinite ? green : 1.0)),
            blue: max(1.0, min(upper, blue.isFinite ? blue : 1.0))
        )
    }
}

enum ExposureFormatter: Sendable {
    static func formatShutter(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "AUTO" }
        if seconds >= 0.45 {
            return String(format: "%.1fs", seconds)
        }
        let denominator = Int((1.0 / seconds).rounded())
        return "1/\(max(1, denominator))s"
    }

    static func formatISO(_ iso: Float) -> String {
        guard iso.isFinite, iso > 0 else { return "AUTO" }
        return "\(Int(iso.rounded()))"
    }

    static func formatFocus(_ lensPosition: Float, isInfinityLocked: Bool) -> String {
        if isInfinityLocked || lensPosition >= 0.995 {
            return "∞"
        }
        return String(format: "%.2f", max(0, min(1, lensPosition)))
    }

    static func formatKelvin(_ kelvin: Float) -> String {
        let rounded = Int((kelvin / 50.0).rounded()) * 50
        return "\(rounded)K"
    }

    static func formatEV(_ ev: Float) -> String {
        if abs(ev) < 0.05 {
            return "0.0 EV"
        }
        return String(format: "%+.1f EV", ev)
    }

    /// Logarithmic mapping from normalized [0, 1] dial position to [minValue, maxValue].
    static func logValue(normalized: Double, min minValue: Double, max maxValue: Double) -> Double {
        let t = Swift.max(0.0, Swift.min(1.0, normalized))
        guard minValue > 0, maxValue > minValue else { return minValue }
        return minValue * pow(maxValue / minValue, t)
    }

    /// Inverse logarithmic mapping from [minValue, maxValue] to normalized [0, 1].
    static func normalizedLog(value: Double, min minValue: Double, max maxValue: Double) -> Double {
        guard minValue > 0, maxValue > minValue else { return 0 }
        let clamped = Swift.max(minValue, Swift.min(maxValue, value))
        return log(clamped / minValue) / log(maxValue / minValue)
    }
}

struct LiveCameraTelemetry: Sendable, Equatable {
    var iso: Float = 100
    var shutterSeconds: Double = 1.0 / 60.0
    var lensPosition: Float = 0.5
    var whiteBalanceKelvin: Float = 5200
    var whiteBalanceTint: Float = 0
    var exposureTargetOffset: Float = 0
}

struct ManualControlState: Sendable, Equatable {
    var isoMode: ParameterMode = .auto
    var manualISO: Float = 100

    var shutterMode: ParameterMode = .auto
    var manualShutterSeconds: Double = 1.0 / 60.0

    var focusMode: FocusControlMode = .auto
    var manualLensPosition: Float = 1.0

    var whiteBalanceMode: ParameterMode = .auto
    var whiteBalanceKelvin: Float = 5000
    var whiteBalanceTint: Float = 0

    var exposureBiasEV: Float = 0
    var isAEAFLocked: Bool = false

    var requiresPhysicalLens: Bool {
        isoMode == .manual || shutterMode == .manual || focusMode != .auto
    }
}
