import SwiftUI

@main
struct NocturneApp: App {
    @State private var cameraEngine = CameraEngine()
    @State private var thermalMonitor = ThermalMonitor()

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
                        thermalMonitor: thermalMonitor
                    )
                }
            }
            .preferredColorScheme(.dark)
        }
    }
}
