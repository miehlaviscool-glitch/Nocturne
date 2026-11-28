import SwiftUI

@main
struct NocturneApp: App {
    @State private var cameraEngine = CameraEngine()
    @State private var thermalMonitor = ThermalMonitor()
    @State private var deviceStatus = DeviceStatusMonitor()
    @State private var locationManager = LocationTagManager()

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
                        locationManager: locationManager
                    )
                }
            }
            .preferredColorScheme(.dark)
        }
    }
}
