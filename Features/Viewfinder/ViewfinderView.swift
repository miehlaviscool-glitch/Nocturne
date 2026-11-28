import SwiftUI
import UIKit

struct ViewfinderView: View {
    let cameraEngine: CameraEngine
    let thermalMonitor: ThermalMonitor

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            viewfinderCanvas
                .ignoresSafeArea()

            VStack(spacing: 12) {
                topHUD
                if let warning = thermalMonitor.warningMessage {
                    statusBanner(
                        icon: "thermometer.high",
                        text: warning,
                        tint: .orange
                    )
                }
                if case .interrupted(let reason) = cameraEngine.sessionState {
                    statusBanner(
                        icon: "pause.circle.fill",
                        text: reason.displayMessage,
                        tint: .yellow
                    )
                }
                if case .failed(let message) = cameraEngine.sessionState {
                    errorBanner(message: message)
                }

                Spacer()

                bottomStatusBar
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .statusBarHidden(false)
        .task {
            await cameraEngine.start()
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .active:
                Task {
                    await cameraEngine.handleSceneDidBecomeActive()
                }
            case .background:
                Task {
                    await cameraEngine.handleSceneDidEnterBackground()
                }
            default:
                break
            }
        }
    }

    @ViewBuilder
    private var viewfinderCanvas: some View {
        switch cameraEngine.authorizationState {
        case .denied, .restricted:
            permissionDeniedView
        case .notDetermined, .authorized:
            if cameraEngine.sessionState == .simulatorUnavailable {
                simulatorCanvas
            } else {
                CameraPreviewView(session: cameraEngine.previewSession)
                    .accessibilityLabel("Live camera viewfinder")
            }
        }
    }

    private var topHUD: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Circle()
                    .fill(statusIndicatorColor)
                    .frame(width: 8, height: 8)
                Text("NOCTURNE")
                    .font(.caption.weight(.bold))
                    .tracking(1.6)
                    .foregroundStyle(.white)
                Text(cameraEngine.sessionState.statusLabel)
                    .font(.caption2.monospaced().weight(.semibold))
                    .foregroundStyle(.white.opacity(0.75))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.ultraThinMaterial, in: Capsule())
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Nocturne status \(cameraEngine.sessionState.statusLabel)")

            Spacer()

            thermalBadge
        }
    }

    private var thermalBadge: some View {
        HStack(spacing: 5) {
            Image(systemName: thermalSymbolName)
                .font(.caption2.weight(.semibold))
            Text(thermalMonitor.level.displayLabel)
                .font(.caption2.monospaced().weight(.semibold))
        }
        .foregroundStyle(thermalTint)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Thermal state \(thermalMonitor.level.displayLabel)")
    }

    private var bottomStatusBar: some View {
        VStack(spacing: 8) {
            if let lens = cameraEngine.activeLens {
                HStack(spacing: 12) {
                    Text(lens.shortLabel)
                        .font(.caption.monospaced().weight(.bold))
                        .foregroundStyle(Color.accentColor)
                    Text(lens.localizedName)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(1)
                    Spacer()
                    Text(
                        String(
                            format: "ISO %.0f–%.0f · MAX %.2fs",
                            lens.minISO,
                            lens.maxISO,
                            lens.maxExposureSeconds
                        )
                    )
                    .font(.caption2.monospaced())
                    .foregroundStyle(.white.opacity(0.75))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(.white.opacity(0.14), lineWidth: 1)
                )
            }
        }
    }

    private var permissionDeniedView: some View {
        VStack(spacing: 16) {
            Image(systemName: "camera.fill")
                .font(.system(size: 44))
                .foregroundStyle(Color.accentColor)
            Text("Camera Access Required")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
            Text("Nocturne needs access to your iPhone camera to display the live viewfinder and capture sky photography.")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    openURL(url)
                }
            } label: {
                Text("Open Settings")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 11)
                    .background(Color.accentColor, in: Capsule())
            }
            .accessibilityLabel("Open iOS Settings to enable camera access")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
    }

    private var simulatorCanvas: some View {
        VStack(spacing: 14) {
            Image(systemName: "moon.stars.fill")
                .font(.system(size: 52))
                .foregroundStyle(Color.accentColor)
            Text("Nocturne Live Preview")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
            Text("iOS Simulator does not expose physical camera hardware. Sideload Nocturne.ipa onto an iPhone to use the live AVFoundation viewfinder.")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.72))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.03, green: 0.05, blue: 0.12),
                    Color.black
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private func statusBanner(icon: String, text: String, tint: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(tint)
            Text(text)
                .font(.caption)
                .foregroundStyle(.white)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(tint.opacity(0.5), lineWidth: 1)
        )
    }

    private func errorBanner(message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            Text(message)
                .font(.caption)
                .foregroundStyle(.white)
            Spacer(minLength: 0)
            Button("Retry") {
                Task {
                    await cameraEngine.start()
                }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(Color.accentColor)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.red.opacity(0.5), lineWidth: 1)
        )
    }

    private var statusIndicatorColor: Color {
        switch cameraEngine.sessionState {
        case .running:
            .green
        case .configuring:
            .orange
        case .interrupted:
            .yellow
        case .failed:
            .red
        case .idle, .simulatorUnavailable:
            .gray
        }
    }

    private var thermalSymbolName: String {
        switch thermalMonitor.level {
        case .nominal:
            "thermometer.low"
        case .fair:
            "thermometer.medium"
        case .serious, .critical:
            "thermometer.high"
        }
    }

    private var thermalTint: Color {
        switch thermalMonitor.level {
        case .nominal:
            .white.opacity(0.85)
        case .fair:
            .yellow
        case .serious:
            .orange
        case .critical:
            .red
        }
    }
}
