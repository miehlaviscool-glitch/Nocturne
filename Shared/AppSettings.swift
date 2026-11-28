import Foundation
import Observation

struct AppSettingsData: Codable, Sendable, Equatable {
    var hasCompletedOnboarding: Bool = false
    var defaultFormat: CaptureOutputFormat = .heif
    var gridType: GridOverlayType = .ruleOfThirds
    var showHistogram: Bool = true
    var focusPeakingEnabled: Bool = false
    var zebrasEnabled: Bool = false
    var zebraThreshold: Float = 0.95
    var showHorizonLevel: Bool = true
    var redNightModeEnabled: Bool = false
    var shutterSoundEnabled: Bool = false
    var hapticsEnabled: Bool = true
    var locationTaggingEnabled: Bool = true
    var stackingQuality: StackingQualityPreference = .balanced
    var alwaysExport16BitTIFF: Bool = false
    var saveSessionHistory: Bool = true
}

@Observable
@MainActor
final class AppSettingsStore {
    var data: AppSettingsData {
        didSet {
            persist()
        }
    }

    private let defaultsKey = "com.nocturne.camera.settings.v1"
    private let userDefaults: UserDefaults

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        if let raw = userDefaults.data(forKey: defaultsKey),
           let decoded = try? JSONDecoder().decode(AppSettingsData.self, from: raw) {
            self.data = decoded
        } else {
            self.data = AppSettingsData()
        }
    }

    func apply(to cameraEngine: CameraEngine, theme: NocturneTheme) {
        cameraEngine.selectedFormat = data.defaultFormat
        cameraEngine.locationTaggingEnabled = data.locationTaggingEnabled
        cameraEngine.shutterSoundEnabled = data.shutterSoundEnabled
        cameraEngine.stackingQualityPreference = data.stackingQuality
        cameraEngine.alwaysExport16BitTIFF = data.alwaysExport16BitTIFF
        cameraEngine.aidsConfig = ViewfinderAidsConfig(
            showHistogram: data.showHistogram,
            focusPeakingEnabled: data.focusPeakingEnabled,
            zebrasEnabled: data.zebrasEnabled,
            zebraThreshold: data.zebraThreshold,
            showHorizonLevel: data.showHorizonLevel,
            gridType: data.gridType,
            focusLoupeEnabled: cameraEngine.aidsConfig.focusLoupeEnabled,
            redNightModeEnabled: data.redNightModeEnabled
        )
        theme.isRedNightMode = data.redNightModeEnabled
    }

    private func persist() {
        if let encoded = try? JSONEncoder().encode(data) {
            userDefaults.set(encoded, forKey: defaultsKey)
        }
    }
}
