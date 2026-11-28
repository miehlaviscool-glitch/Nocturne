import SwiftUI

@main
struct NocturneApp: App {
    @State private var cameraEngine = CameraEngine()
    @State private var thermalMonitor = ThermalMonitor()
    @State private var deviceStatus = DeviceStatusMonitor()
    @State private var locationManager = LocationTagManager()
    @State private var motionMonitor = MotionStabilityMonitor()
    @State private var theme = NocturneTheme()
    @State private var presetStore = PresetStore()
    @State private var settingsStore = AppSettingsStore()
    @State private var galleryStore = SessionGalleryStore()

    private var isRunningUnitTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if isRunningUnitTests {
                    Color.black
                        .ignoresSafeArea()
                } else {
                    ViewfinderView(
                        cameraEngine: cameraEngine,
                        thermalMonitor: thermalMonitor,
                        deviceStatus: deviceStatus,
                        locationManager: locationManager,
                        motionMonitor: motionMonitor,
                        theme: theme,
                        presetStore: presetStore,
                        settingsStore: settingsStore,
                        galleryStore: galleryStore
                    )
                }
            }
            .preferredColorScheme(.dark)
        }
    }
}
