import Foundation

enum PresetCategory: String, Codable, Sendable, CaseIterable {
    case astro
    case sky
    case night
    case longExposure
    case specialEvent
    case custom
}

enum LensPreference: String, Codable, Sendable, CaseIterable {
    case ultraWide
    case wide
    case maxTelephoto
    case userSelected
}

enum FocusPreference: Codable, Sendable, Equatable {
    case auto
    case infinityLock
    case manual(Float)
}

enum StackMode: String, Codable, Sendable, CaseIterable {
    case singleFrame
    case mean
    case median
    case sigmaClippedMean
    case lightenMax
    case cometTrails
    case hdrExposureFusion
}

enum AlignmentMode: String, Codable, Sendable, CaseIterable {
    case none
    case translational
    case homographic
    case starCentroid
}

enum CaptureFormatPreference: String, Codable, Sendable, CaseIterable {
    case heif
    case jpeg
    case bayerRAW
    case appleProRAW
    case rawPlusHEIF
}

struct ExposurePresetConfig: Codable, Sendable, Equatable {
    var isoMode: String
    var targetISO: Float?
    var shutterMode: String
    var targetShutterSeconds: Double?
    var preferMaxHardwareShutter: Bool
    var exposureBiasEV: Float
    var whiteBalanceKelvin: Int?
    var whiteBalanceTint: Float
}

struct StackingPresetConfig: Codable, Sendable, Equatable {
    var mode: StackMode
    var frameCount: Int
    var alignment: AlignmentMode
    var requiresTripod: Bool
    var useDarkFrameSubtraction: Bool
    var hotPixelRemoval: Bool
    var luckyImagingKeepFraction: Double?
    var sigmaThreshold: Double
}

struct CapturePreset: Identifiable, Codable, Sendable, Equatable {
    let id: String
    var name: String
    var symbolName: String
    var category: PresetCategory
    var summary: String
    var lensPreference: LensPreference
    var focus: FocusPreference
    var format: CaptureFormatPreference
    var exposure: ExposurePresetConfig
    var stacking: StackingPresetConfig
    var guidanceTips: [String]
    var requiresSafetyWarning: Bool
    var isBuiltIn: Bool

    static let standardPro = CapturePreset(
        id: "standard-pro",
        name: "Pro Manual",
        symbolName: "camera.aperture",
        category: .sky,
        summary: "Full manual camera controls with single-frame capture.",
        lensPreference: .wide,
        focus: .auto,
        format: .heif,
        exposure: ExposurePresetConfig(
            isoMode: "auto",
            targetISO: nil,
            shutterMode: "auto",
            targetShutterSeconds: nil,
            preferMaxHardwareShutter: false,
            exposureBiasEV: 0,
            whiteBalanceKelvin: nil,
            whiteBalanceTint: 0
        ),
        stacking: StackingPresetConfig(
            mode: .singleFrame,
            frameCount: 1,
            alignment: .none,
            requiresTripod: false,
            useDarkFrameSubtraction: false,
            hotPixelRemoval: false,
            luckyImagingKeepFraction: nil,
            sigmaThreshold: 2.5
        ),
        guidanceTips: [
            "Tap the viewfinder to meter and lock focus.",
            "Switch lenses or adjust ISO, shutter, and focus manually."
        ],
        requiresSafetyWarning: false,
        isBuiltIn: true
    )

    static let starsBaseline = CapturePreset(
        id: "stars-astro",
        name: "Stars / Astro",
        symbolName: "sparkles",
        category: .astro,
        summary: "Tripod-stabilized star-aligned sigma-clipped frame stack.",
        lensPreference: .wide,
        focus: .infinityLock,
        format: .heif,
        exposure: ExposurePresetConfig(
            isoMode: "manual",
            targetISO: 3200,
            shutterMode: "manual",
            targetShutterSeconds: 1.0,
            preferMaxHardwareShutter: true,
            exposureBiasEV: 0,
            whiteBalanceKelvin: 4000,
            whiteBalanceTint: 0
        ),
        stacking: StackingPresetConfig(
            mode: .sigmaClippedMean,
            frameCount: 30,
            alignment: .starCentroid,
            requiresTripod: true,
            useDarkFrameSubtraction: true,
            hotPixelRemoval: true,
            luckyImagingKeepFraction: nil,
            sigmaThreshold: 2.5
        ),
        guidanceTips: [
            "Mount iPhone on a tripod and wait for the Tripod lock indicator.",
            "Lock focus to infinity (∞) and enable Red Night Mode to preserve dark adaptation."
        ],
        requiresSafetyWarning: false,
        isBuiltIn: true
    )
}
