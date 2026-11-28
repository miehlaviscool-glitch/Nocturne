import Foundation

enum PresetCategory: String, Codable, Sendable, CaseIterable {
    case astro
    case sky
    case night
    case longExposure
    case specialEvent
    case custom

    var displayTitle: String {
        switch self {
        case .astro: "Astro"
        case .sky: "Sky"
        case .night: "Night"
        case .longExposure: "Long Exposure"
        case .specialEvent: "Events"
        case .custom: "Custom"
        }
    }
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

    var displayName: String {
        switch self {
        case .singleFrame: "Single Frame"
        case .mean: "Mean Stack"
        case .median: "Median Stack"
        case .sigmaClippedMean: "Sigma-Clipped Mean"
        case .lightenMax: "Lighten / Max"
        case .cometTrails: "Comet Trails"
        case .hdrExposureFusion: "HDR Exposure Fusion"
        }
    }
}

enum AlignmentMode: String, Codable, Sendable, CaseIterable {
    case none
    case translational
    case homographic
    case starCentroid

    var displayName: String {
        switch self {
        case .none: "None"
        case .translational: "Translational"
        case .homographic: "Homographic"
        case .starCentroid: "Star Centroid"
        }
    }
}

enum CaptureFormatPreference: String, Codable, Sendable, CaseIterable {
    case heif
    case jpeg
    case bayerRAW
    case appleProRAW
    case rawPlusHEIF

    var outputFormat: CaptureOutputFormat {
        switch self {
        case .heif: .heif
        case .jpeg: .jpeg
        case .bayerRAW: .bayerRAW
        case .appleProRAW: .appleProRAW
        case .rawPlusHEIF: .rawPlusHEIF
        }
    }
}

enum SpecialCaptureBehavior: String, Codable, Sendable, CaseIterable, Equatable {
    case none
    case moonSpotMeter
    case milkyWayCore
    case starTrailsTimelapse
    case goldenHourCountdown
    case blueHourCountdown
    case lightningAutoTrigger
    case meteorStreakComposite
    case silkyWaterND
    case eclipseSafetyBracket
    case issGuidance
}

enum SimulatedNDStops: Int, Codable, Sendable, CaseIterable, Identifiable {
    case nd4 = 2
    case nd8 = 3
    case nd16 = 4
    case nd64 = 6

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .nd4: "ND4 (2 stops)"
        case .nd8: "ND8 (3 stops)"
        case .nd16: "ND16 (4 stops)"
        case .nd64: "ND64 (6 stops)"
        }
    }

    var frameCount: Int {
        switch self {
        case .nd4: 8
        case .nd8: 16
        case .nd16: 32
        case .nd64: 60
        }
    }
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
    var cometDecay: Float
    var hdrBracketEVs: [Float]
    var exportTimelapseVideo: Bool

    init(
        mode: StackMode,
        frameCount: Int,
        alignment: AlignmentMode,
        requiresTripod: Bool,
        useDarkFrameSubtraction: Bool,
        hotPixelRemoval: Bool,
        luckyImagingKeepFraction: Double?,
        sigmaThreshold: Double,
        cometDecay: Float = 0.965,
        hdrBracketEVs: [Float] = [-2.0, 0.0, 2.0],
        exportTimelapseVideo: Bool = false
    ) {
        self.mode = mode
        self.frameCount = frameCount
        self.alignment = alignment
        self.requiresTripod = requiresTripod
        self.useDarkFrameSubtraction = useDarkFrameSubtraction
        self.hotPixelRemoval = hotPixelRemoval
        self.luckyImagingKeepFraction = luckyImagingKeepFraction
        self.sigmaThreshold = sigmaThreshold
        self.cometDecay = cometDecay
        self.hdrBracketEVs = hdrBracketEVs
        self.exportTimelapseVideo = exportTimelapseVideo
    }
}

struct PostProcessingPresetConfig: Codable, Sendable, Equatable {
    var sharpenAmount: Float = 0.0
    var noiseReductionAmount: Float = 0.25
    var contrastBoost: Float = 0.1
    var dehazeAmount: Float = 0.0
    var export16BitTIFF: Bool = false
}

struct CapturePreset: Identifiable, Codable, Sendable, Equatable {
    let id: String
    var name: String
    var shortBadge: String
    var symbolName: String
    var category: PresetCategory
    var summary: String
    var lensPreference: LensPreference
    var focus: FocusPreference
    var format: CaptureFormatPreference
    var exposure: ExposurePresetConfig
    var stacking: StackingPresetConfig
    var postProcessing: PostProcessingPresetConfig
    var specialBehavior: SpecialCaptureBehavior
    var guidanceTips: [String]
    var requiresSafetyWarning: Bool
    var isBuiltIn: Bool

    func makeStackingJobConfig(
        quality: StackingQualityPreference = .balanced,
        ndStops: SimulatedNDStops = .nd16,
        cometTrailsOverride: Bool? = nil
    ) -> StackingJobConfig {
        var mode = stacking.mode
        var frames = stacking.frameCount

        if specialBehavior == .silkyWaterND {
            mode = .mean
            frames = ndStops.frameCount
        }
        if specialBehavior == .starTrailsTimelapse, let comet = cometTrailsOverride {
            mode = comet ? .cometTrails : .lightenMax
        }

        return StackingJobConfig(
            mode: mode,
            targetFrames: frames,
            alignment: stacking.alignment,
            useDarkFrame: stacking.useDarkFrameSubtraction,
            hotPixelRemoval: stacking.hotPixelRemoval,
            sigmaThreshold: stacking.sigmaThreshold,
            cometDecay: stacking.cometDecay,
            luckyKeepFraction: stacking.luckyImagingKeepFraction,
            sharpenAmount: postProcessing.sharpenAmount,
            noiseReductionAmount: postProcessing.noiseReductionAmount,
            contrastBoost: postProcessing.contrastBoost,
            dehazeAmount: postProcessing.dehazeAmount,
            export16BitTIFF: postProcessing.export16BitTIFF,
            quality: quality,
            hdrBracketEVs: stacking.hdrBracketEVs
        )
    }

    static let standardPro = PresetCatalog.standardPro
    static let starsBaseline = PresetCatalog.starsAstro
}

// MARK: - Complete Built-in Preset Catalog (Pro Manual + All 16 Astro & Sky Presets)

enum PresetCatalog: Sendable {
    static let standardPro = CapturePreset(
        id: "standard-pro",
        name: "Pro Manual",
        shortBadge: "PRO",
        symbolName: "camera.aperture",
        category: .sky,
        summary: "Full manual camera controls with single-frame RAW/HEIF capture.",
        lensPreference: .userSelected,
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
        postProcessing: PostProcessingPresetConfig(),
        specialBehavior: .none,
        guidanceTips: [
            "Tap to meter & focus; press and hold to lock AE/AF.",
            "Switch physical lenses and dial ISO, shutter, focus, or Kelvin WB."
        ],
        requiresSafetyWarning: false,
        isBuiltIn: true
    )

    static let moon = CapturePreset(
        id: "moon",
        name: "Moon",
        shortBadge: "MOON",
        symbolName: "moon.fill",
        category: .astro,
        summary: "Max telephoto, low ISO, fast shutter, lucky-imaging burst stack + crater sharpening.",
        lensPreference: .maxTelephoto,
        focus: .infinityLock,
        format: .heif,
        exposure: ExposurePresetConfig(
            isoMode: "manual",
            targetISO: 50,
            shutterMode: "manual",
            targetShutterSeconds: 1.0 / 500.0,
            preferMaxHardwareShutter: false,
            exposureBiasEV: -2.0,
            whiteBalanceKelvin: 5200,
            whiteBalanceTint: 0
        ),
        stacking: StackingPresetConfig(
            mode: .sigmaClippedMean,
            frameCount: 36,
            alignment: .translational,
            requiresTripod: false,
            useDarkFrameSubtraction: false,
            hotPixelRemoval: true,
            luckyImagingKeepFraction: 0.35,
            sigmaThreshold: 2.2
        ),
        postProcessing: PostProcessingPresetConfig(
            sharpenAmount: 0.65,
            noiseReductionAmount: 0.15,
            contrastBoost: 0.22,
            dehazeAmount: 0.12
        ),
        specialBehavior: .moonSpotMeter,
        guidanceTips: [
            "The Moon is sunlit rock — keep ISO low (50–100) and shutter fast (1/250–1/1000s) so craters never clip.",
            "Tap directly on the lunar disk to spot-meter, lock ∞ focus, and brace against a rail or tripod."
        ],
        requiresSafetyWarning: false,
        isBuiltIn: true
    )

    static let starsAstro = CapturePreset(
        id: "stars-astro",
        name: "Stars / Astro",
        shortBadge: "STARS",
        symbolName: "sparkles",
        category: .astro,
        summary: "Wide lens, ∞ focus, max hardware shutter, 30-frame star-aligned sigma-clipped stack with dark frame.",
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
        postProcessing: PostProcessingPresetConfig(
            sharpenAmount: 0.18,
            noiseReductionAmount: 0.35,
            contrastBoost: 0.25,
            dehazeAmount: 0.20
        ),
        specialBehavior: .none,
        guidanceTips: [
            "Tripod required — wait for the green TRIPOD lock badge before capturing.",
            "Sigma-clipping automatically removes satellites and airplane streaks from your stack."
        ],
        requiresSafetyWarning: false,
        isBuiltIn: true
    )

    static let milkyWay = CapturePreset(
        id: "milky-way",
        name: "Milky Way",
        shortBadge: "GALAXY",
        symbolName: "aqi.medium",
        category: .astro,
        summary: "Galactic core preset: 45-frame star-aligned stack, dark frame, dust-lane clarity & offline core tracker.",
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
            whiteBalanceKelvin: 3900,
            whiteBalanceTint: 4
        ),
        stacking: StackingPresetConfig(
            mode: .sigmaClippedMean,
            frameCount: 45,
            alignment: .starCentroid,
            requiresTripod: true,
            useDarkFrameSubtraction: true,
            hotPixelRemoval: true,
            luckyImagingKeepFraction: nil,
            sigmaThreshold: 2.3
        ),
        postProcessing: PostProcessingPresetConfig(
            sharpenAmount: 0.22,
            noiseReductionAmount: 0.32,
            contrastBoost: 0.36,
            dehazeAmount: 0.32,
            export16BitTIFF: true
        ),
        specialBehavior: .milkyWayCore,
        guidanceTips: [
            "Open the Sky Planner or AR overlay to locate Sagittarius A* (Galactic Core).",
            "Shoot during astronomical twilight or darker when Moon interference is below 20%."
        ],
        requiresSafetyWarning: false,
        isBuiltIn: true
    )

    static let starTrails = CapturePreset(
        id: "star-trails",
        name: "Star Trails",
        shortBadge: "TRAILS",
        symbolName: "circle.dashed",
        category: .astro,
        summary: "Max/lighten long accumulation with optional comet fading tails and MP4 timelapse export.",
        lensPreference: .wide,
        focus: .infinityLock,
        format: .heif,
        exposure: ExposurePresetConfig(
            isoMode: "manual",
            targetISO: 800,
            shutterMode: "manual",
            targetShutterSeconds: 1.0,
            preferMaxHardwareShutter: true,
            exposureBiasEV: 0,
            whiteBalanceKelvin: 4000,
            whiteBalanceTint: 0
        ),
        stacking: StackingPresetConfig(
            mode: .lightenMax,
            frameCount: 120,
            alignment: .none,
            requiresTripod: true,
            useDarkFrameSubtraction: false,
            hotPixelRemoval: true,
            luckyImagingKeepFraction: nil,
            sigmaThreshold: 3.0,
            cometDecay: 0.975,
            exportTimelapseVideo: true
        ),
        postProcessing: PostProcessingPresetConfig(
            sharpenAmount: 0.1,
            noiseReductionAmount: 0.2,
            contrastBoost: 0.18,
            dehazeAmount: 0.12
        ),
        specialBehavior: .starTrailsTimelapse,
        guidanceTips: [
            "Mount on a rigid tripod and plug in a power bank for multi-minute trail arcs.",
            "Toggle Comet Trails for tapered star streaks; tap Finish & Save anytime to export photo + timelapse."
        ],
        requiresSafetyWarning: false,
        isBuiltIn: true
    )

    static let skyClouds = CapturePreset(
        id: "sky-clouds",
        name: "Sky / Clouds",
        shortBadge: "CLOUDS",
        symbolName: "cloud.sun.fill",
        category: .sky,
        summary: "3-frame HDR exposure fusion with polarizer-style contrast and atmospheric dehaze.",
        lensPreference: .wide,
        focus: .infinityLock,
        format: .heif,
        exposure: ExposurePresetConfig(
            isoMode: "auto",
            targetISO: nil,
            shutterMode: "auto",
            targetShutterSeconds: nil,
            preferMaxHardwareShutter: false,
            exposureBiasEV: 0,
            whiteBalanceKelvin: 5600,
            whiteBalanceTint: 0
        ),
        stacking: StackingPresetConfig(
            mode: .hdrExposureFusion,
            frameCount: 3,
            alignment: .translational,
            requiresTripod: false,
            useDarkFrameSubtraction: false,
            hotPixelRemoval: false,
            luckyImagingKeepFraction: nil,
            sigmaThreshold: 2.5,
            hdrBracketEVs: [-1.5, 0.0, 1.5]
        ),
        postProcessing: PostProcessingPresetConfig(
            sharpenAmount: 0.22,
            noiseReductionAmount: 0.1,
            contrastBoost: 0.38,
            dehazeAmount: 0.36
        ),
        specialBehavior: .none,
        guidanceTips: [
            "Hold steady for ~1 second while the 3 HDR brackets fuse cloud highlights and shadows.",
            "Use ultra-wide 0.5× for dramatic sweeping storm fronts."
        ],
        requiresSafetyWarning: false,
        isBuiltIn: true
    )

    static let goldenHour = CapturePreset(
        id: "golden-hour",
        name: "Golden Hour",
        shortBadge: "GOLDEN",
        symbolName: "sun.horizon.fill",
        category: .sky,
        summary: "Warm 6200K WB and highlight-protecting HDR bracket merge with golden-hour countdown.",
        lensPreference: .wide,
        focus: .infinityLock,
        format: .heif,
        exposure: ExposurePresetConfig(
            isoMode: "auto",
            targetISO: nil,
            shutterMode: "auto",
            targetShutterSeconds: nil,
            preferMaxHardwareShutter: false,
            exposureBiasEV: -0.3,
            whiteBalanceKelvin: 6200,
            whiteBalanceTint: 6
        ),
        stacking: StackingPresetConfig(
            mode: .hdrExposureFusion,
            frameCount: 3,
            alignment: .translational,
            requiresTripod: false,
            useDarkFrameSubtraction: false,
            hotPixelRemoval: false,
            luckyImagingKeepFraction: nil,
            sigmaThreshold: 2.5,
            hdrBracketEVs: [-2.0, 0.0, 1.5]
        ),
        postProcessing: PostProcessingPresetConfig(
            sharpenAmount: 0.16,
            noiseReductionAmount: 0.12,
            contrastBoost: 0.28,
            dehazeAmount: 0.18
        ),
        specialBehavior: .goldenHourCountdown,
        guidanceTips: [
            "6200K locks warm sunset hues instead of letting auto WB neutralize them.",
            "The -2 EV bracket protects the solar disc from blowing out."
        ],
        requiresSafetyWarning: false,
        isBuiltIn: true
    )

    static let blueHour = CapturePreset(
        id: "blue-hour",
        name: "Blue Hour",
        shortBadge: "BLUE",
        symbolName: "twilight",
        category: .sky,
        summary: "Cool 4200K WB and 8-frame clean-noise stack with blue-hour twilight countdown.",
        lensPreference: .wide,
        focus: .infinityLock,
        format: .heif,
        exposure: ExposurePresetConfig(
            isoMode: "manual",
            targetISO: 400,
            shutterMode: "manual",
            targetShutterSeconds: 0.25,
            preferMaxHardwareShutter: false,
            exposureBiasEV: 0,
            whiteBalanceKelvin: 4200,
            whiteBalanceTint: -4
        ),
        stacking: StackingPresetConfig(
            mode: .mean,
            frameCount: 8,
            alignment: .homographic,
            requiresTripod: false,
            useDarkFrameSubtraction: false,
            hotPixelRemoval: true,
            luckyImagingKeepFraction: nil,
            sigmaThreshold: 2.5
        ),
        postProcessing: PostProcessingPresetConfig(
            sharpenAmount: 0.15,
            noiseReductionAmount: 0.30,
            contrastBoost: 0.20,
            dehazeAmount: 0.15
        ),
        specialBehavior: .blueHourCountdown,
        guidanceTips: [
            "Shoot 15–30 minutes after sunset or before sunrise when city lights balance twilight sky.",
            "Homographic alignment keeps handheld bursts crisp."
        ],
        requiresSafetyWarning: false,
        isBuiltIn: true
    )

    static let nightCity = CapturePreset(
        id: "night-city",
        name: "Night City",
        shortBadge: "CITY",
        symbolName: "building.2.fill",
        category: .night,
        summary: "Handheld-friendly 10-frame aligned short stack with street-light highlight protection.",
        lensPreference: .wide,
        focus: .auto,
        format: .heif,
        exposure: ExposurePresetConfig(
            isoMode: "auto",
            targetISO: nil,
            shutterMode: "auto",
            targetShutterSeconds: nil,
            preferMaxHardwareShutter: false,
            exposureBiasEV: -0.7,
            whiteBalanceKelvin: 4400,
            whiteBalanceTint: 0
        ),
        stacking: StackingPresetConfig(
            mode: .sigmaClippedMean,
            frameCount: 10,
            alignment: .homographic,
            requiresTripod: false,
            useDarkFrameSubtraction: false,
            hotPixelRemoval: true,
            luckyImagingKeepFraction: nil,
            sigmaThreshold: 2.5
        ),
        postProcessing: PostProcessingPresetConfig(
            sharpenAmount: 0.24,
            noiseReductionAmount: 0.32,
            contrastBoost: 0.22,
            dehazeAmount: 0.16
        ),
        specialBehavior: .none,
        guidanceTips: [
            "-0.7 EV prevents neon signs and street lamps from clipping while stacking cleans shadow noise.",
            "Hold arms tucked against your body during the ~1.5s burst."
        ],
        requiresSafetyWarning: false,
        isBuiltIn: true
    )

    static let aurora = CapturePreset(
        id: "aurora",
        name: "Aurora",
        shortBadge: "AURORA",
        symbolName: "wind",
        category: .astro,
        summary: "Fast 4-frame (1–4s equivalent) stack tuned for emerald/violet curtains without smearing pillars.",
        lensPreference: .wide,
        focus: .infinityLock,
        format: .heif,
        exposure: ExposurePresetConfig(
            isoMode: "manual",
            targetISO: 2500,
            shutterMode: "manual",
            targetShutterSeconds: 1.0,
            preferMaxHardwareShutter: true,
            exposureBiasEV: 0,
            whiteBalanceKelvin: 3600,
            whiteBalanceTint: -6
        ),
        stacking: StackingPresetConfig(
            mode: .mean,
            frameCount: 4,
            alignment: .starCentroid,
            requiresTripod: true,
            useDarkFrameSubtraction: false,
            hotPixelRemoval: true,
            luckyImagingKeepFraction: nil,
            sigmaThreshold: 2.5
        ),
        postProcessing: PostProcessingPresetConfig(
            sharpenAmount: 0.15,
            noiseReductionAmount: 0.28,
            contrastBoost: 0.28,
            dehazeAmount: 0.18
        ),
        specialBehavior: .none,
        guidanceTips: [
            "Short 4-frame cadence preserves fast-dancing aurora rays instead of blurring them into green mush.",
            "3600K WB keeps greens and magenta crowns vivid."
        ],
        requiresSafetyWarning: false,
        isBuiltIn: true
    )

    static let lightning = CapturePreset(
        id: "lightning",
        name: "Lightning",
        shortBadge: "BOLT",
        symbolName: "bolt.fill",
        category: .specialEvent,
        summary: "Continuous frame differencing automatically triggers capture the instant a lightning bolt flashes.",
        lensPreference: .wide,
        focus: .infinityLock,
        format: .heif,
        exposure: ExposurePresetConfig(
            isoMode: "manual",
            targetISO: 200,
            shutterMode: "manual",
            targetShutterSeconds: 0.5,
            preferMaxHardwareShutter: false,
            exposureBiasEV: -0.5,
            whiteBalanceKelvin: 4500,
            whiteBalanceTint: 0
        ),
        stacking: StackingPresetConfig(
            mode: .singleFrame,
            frameCount: 1,
            alignment: .none,
            requiresTripod: true,
            useDarkFrameSubtraction: false,
            hotPixelRemoval: true,
            luckyImagingKeepFraction: nil,
            sigmaThreshold: 2.5
        ),
        postProcessing: PostProcessingPresetConfig(
            sharpenAmount: 0.20,
            noiseReductionAmount: 0.20,
            contrastBoost: 0.26,
            dehazeAmount: 0.15
        ),
        specialBehavior: .lightningAutoTrigger,
        guidanceTips: [
            "Tap Shutter to ARM the lightning detector — Nocturne watches live frame deltas and fires automatically on flashes.",
            "Stay indoors or in a hard-topped vehicle away from open ground."
        ],
        requiresSafetyWarning: false,
        isBuiltIn: true
    )

    static let fireworks = CapturePreset(
        id: "fireworks",
        name: "Fireworks",
        shortBadge: "BURST",
        symbolName: "fireworks",
        category: .night,
        summary: "Low ISO, ∞ focus, lighten-blend stack over burst window to layer multiple firework blooms.",
        lensPreference: .wide,
        focus: .infinityLock,
        format: .heif,
        exposure: ExposurePresetConfig(
            isoMode: "manual",
            targetISO: 80,
            shutterMode: "manual",
            targetShutterSeconds: 0.5,
            preferMaxHardwareShutter: false,
            exposureBiasEV: -1.0,
            whiteBalanceKelvin: 4200,
            whiteBalanceTint: 0
        ),
        stacking: StackingPresetConfig(
            mode: .lightenMax,
            frameCount: 16,
            alignment: .none,
            requiresTripod: true,
            useDarkFrameSubtraction: false,
            hotPixelRemoval: true,
            luckyImagingKeepFraction: nil,
            sigmaThreshold: 2.5
        ),
        postProcessing: PostProcessingPresetConfig(
            sharpenAmount: 0.18,
            noiseReductionAmount: 0.15,
            contrastBoost: 0.25,
            dehazeAmount: 0.10
        ),
        specialBehavior: .none,
        guidanceTips: [
            "Start the stack just as a shell launches, then tap Finish & Save before smoke muddies the frame.",
            "Low ISO keeps bright sparks saturated rather than pure white."
        ],
        requiresSafetyWarning: false,
        isBuiltIn: true
    )

    static let lightTrails = CapturePreset(
        id: "light-trails",
        name: "Light Trails",
        shortBadge: "LIGHTS",
        symbolName: "car.rear.waves.up",
        category: .longExposure,
        summary: "Live-preview lighten stack for traffic ribbons and light painting; tap Finish & Save anytime.",
        lensPreference: .wide,
        focus: .infinityLock,
        format: .heif,
        exposure: ExposurePresetConfig(
            isoMode: "manual",
            targetISO: 100,
            shutterMode: "manual",
            targetShutterSeconds: 0.5,
            preferMaxHardwareShutter: false,
            exposureBiasEV: -0.5,
            whiteBalanceKelvin: 4300,
            whiteBalanceTint: 0
        ),
        stacking: StackingPresetConfig(
            mode: .lightenMax,
            frameCount: 45,
            alignment: .none,
            requiresTripod: true,
            useDarkFrameSubtraction: false,
            hotPixelRemoval: true,
            luckyImagingKeepFraction: nil,
            sigmaThreshold: 2.5
        ),
        postProcessing: PostProcessingPresetConfig(
            sharpenAmount: 0.15,
            noiseReductionAmount: 0.20,
            contrastBoost: 0.24,
            dehazeAmount: 0.10
        ),
        specialBehavior: .none,
        guidanceTips: [
            "Watch light ribbons build live in the preview card and tap Finish & Save at the perfect moment.",
            "Keep the phone locked on a tripod so static buildings stay tack-sharp."
        ],
        requiresSafetyWarning: false,
        isBuiltIn: true
    )

    static let silkyWater = CapturePreset(
        id: "silky-water",
        name: "Silky Water",
        shortBadge: "ND FLOW",
        symbolName: "water.waves",
        category: .longExposure,
        summary: "Simulated ND filter mean stack with selectable ND4–ND64 stops for silky waterfalls and waves.",
        lensPreference: .wide,
        focus: .auto,
        format: .heif,
        exposure: ExposurePresetConfig(
            isoMode: "manual",
            targetISO: 50,
            shutterMode: "auto",
            targetShutterSeconds: nil,
            preferMaxHardwareShutter: false,
            exposureBiasEV: 0,
            whiteBalanceKelvin: 5400,
            whiteBalanceTint: 0
        ),
        stacking: StackingPresetConfig(
            mode: .mean,
            frameCount: 32,
            alignment: .translational,
            requiresTripod: true,
            useDarkFrameSubtraction: false,
            hotPixelRemoval: false,
            luckyImagingKeepFraction: nil,
            sigmaThreshold: 2.5
        ),
        postProcessing: PostProcessingPresetConfig(
            sharpenAmount: 0.18,
            noiseReductionAmount: 0.22,
            contrastBoost: 0.22,
            dehazeAmount: 0.12
        ),
        specialBehavior: .silkyWaterND,
        guidanceTips: [
            "Pick ND4 (8 frames) through ND64 (60 frames) in the ND bar before firing.",
            "Brace on a tripod or ledge so rocks stay sharp while flowing water turns silky."
        ],
        requiresSafetyWarning: false,
        isBuiltIn: true
    )

    static let meteorShower = CapturePreset(
        id: "meteor-shower",
        name: "Meteor Shower",
        shortBadge: "METEOR",
        symbolName: "sparkle",
        category: .specialEvent,
        summary: "Continuous night monitoring with automatic streak detection that composites meteor frames.",
        lensPreference: .ultraWide,
        focus: .infinityLock,
        format: .heif,
        exposure: ExposurePresetConfig(
            isoMode: "manual",
            targetISO: 3200,
            shutterMode: "manual",
            targetShutterSeconds: 1.0,
            preferMaxHardwareShutter: true,
            exposureBiasEV: 0,
            whiteBalanceKelvin: 3900,
            whiteBalanceTint: 0
        ),
        stacking: StackingPresetConfig(
            mode: .lightenMax,
            frameCount: 90,
            alignment: .starCentroid,
            requiresTripod: true,
            useDarkFrameSubtraction: false,
            hotPixelRemoval: true,
            luckyImagingKeepFraction: nil,
            sigmaThreshold: 2.5
        ),
        postProcessing: PostProcessingPresetConfig(
            sharpenAmount: 0.16,
            noiseReductionAmount: 0.30,
            contrastBoost: 0.28,
            dehazeAmount: 0.20
        ),
        specialBehavior: .meteorStreakComposite,
        guidanceTips: [
            "Point 40–60° away from the shower radiant using ultra-wide 0.5× or 1× for longest meteor trails.",
            "Frames containing bright transient streaks are highlighted and composited automatically."
        ],
        requiresSafetyWarning: false,
        isBuiltIn: true
    )

    static let eclipse = CapturePreset(
        id: "eclipse",
        name: "Eclipse",
        shortBadge: "ECLIPSE",
        symbolName: "moon.circle.fill",
        category: .specialEvent,
        summary: "Mandatory solar safety warning + 5-bracket HDR corona sequence on max optical telephoto.",
        lensPreference: .maxTelephoto,
        focus: .infinityLock,
        format: .heif,
        exposure: ExposurePresetConfig(
            isoMode: "manual",
            targetISO: 50,
            shutterMode: "auto",
            targetShutterSeconds: nil,
            preferMaxHardwareShutter: false,
            exposureBiasEV: 0,
            whiteBalanceKelvin: 5400,
            whiteBalanceTint: 0
        ),
        stacking: StackingPresetConfig(
            mode: .hdrExposureFusion,
            frameCount: 5,
            alignment: .translational,
            requiresTripod: true,
            useDarkFrameSubtraction: false,
            hotPixelRemoval: true,
            luckyImagingKeepFraction: nil,
            sigmaThreshold: 2.5,
            hdrBracketEVs: [-3.0, -1.5, 0.0, 1.5, 3.0]
        ),
        postProcessing: PostProcessingPresetConfig(
            sharpenAmount: 0.35,
            noiseReductionAmount: 0.18,
            contrastBoost: 0.25,
            dehazeAmount: 0.10,
            export16BitTIFF: true
        ),
        specialBehavior: .eclipseSafetyBracket,
        guidanceTips: [
            "ISO 12312-2 certified solar filter REQUIRED over the lens for ALL partial phases.",
            "Only remove the solar filter during 100% totality to capture the 5-bracket solar corona."
        ],
        requiresSafetyWarning: true,
        isBuiltIn: true
    )

    static let issSatellite = CapturePreset(
        id: "iss-satellite",
        name: "ISS / Satellite",
        shortBadge: "ISS",
        symbolName: "antenna.radiowaves.left.and.right",
        category: .specialEvent,
        summary: "Short lighten-trail stack with sky-pass guidance reticle for bright orbital flyovers.",
        lensPreference: .wide,
        focus: .infinityLock,
        format: .heif,
        exposure: ExposurePresetConfig(
            isoMode: "manual",
            targetISO: 1600,
            shutterMode: "manual",
            targetShutterSeconds: 1.0,
            preferMaxHardwareShutter: true,
            exposureBiasEV: 0,
            whiteBalanceKelvin: 4000,
            whiteBalanceTint: 0
        ),
        stacking: StackingPresetConfig(
            mode: .lightenMax,
            frameCount: 15,
            alignment: .none,
            requiresTripod: true,
            useDarkFrameSubtraction: false,
            hotPixelRemoval: true,
            luckyImagingKeepFraction: nil,
            sigmaThreshold: 2.5
        ),
        postProcessing: PostProcessingPresetConfig(
            sharpenAmount: 0.18,
            noiseReductionAmount: 0.25,
            contrastBoost: 0.22,
            dehazeAmount: 0.16
        ),
        specialBehavior: .issGuidance,
        guidanceTips: [
            "Align the guidance arc along the predicted pass azimuth before the station enters the frame.",
            "ISS passes last 2–5 minutes; start capture ~5 seconds before it crosses your framed patch of sky."
        ],
        requiresSafetyWarning: false,
        isBuiltIn: true
    )

    static let allBuiltIn: [CapturePreset] = [
        standardPro,
        moon,
        starsAstro,
        milkyWay,
        starTrails,
        skyClouds,
        goldenHour,
        blueHour,
        nightCity,
        aurora,
        lightning,
        fireworks,
        lightTrails,
        silkyWater,
        meteorShower,
        eclipse,
        issSatellite
    ]
}
