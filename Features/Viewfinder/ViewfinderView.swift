import SwiftUI
import UIKit

struct ViewfinderView: View {
    let cameraEngine: CameraEngine
    let thermalMonitor: ThermalMonitor
    let deviceStatus: DeviceStatusMonitor
    let locationManager: LocationTagManager

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    @State private var showManualDrawer = true
    @State private var showTimerSheet = false
    @State private var currentRotationAngle: CGFloat = 90

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Hidden MPVolumeView for physical volume-button shutter capture
            HiddenVolumeButtonView(monitor: cameraEngine.volumeShutterMonitor)
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)

            viewfinderCanvas
                .ignoresSafeArea()

            focusReticleOverlay
                .ignoresSafeArea()

            if let countdown = cameraEngine.countdownRemaining {
                countdownOverlay(seconds: countdown)
            }

            VStack(spacing: 10) {
                topHUD
                statusBanners

                if cameraEngine.isFocusReticleLocked {
                    aeafLockPill
                }

                Spacer()

                if let toast = cameraEngine.captureToastMessage {
                    toastPill(toast)
                }

                lensSelectorBar

                if showManualDrawer {
                    ManualControlsDrawer(cameraEngine: cameraEngine)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                shutterControlBar
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .statusBarHidden(false)
        .sheet(isPresented: $showTimerSheet) {
            timerAndIntervalometerSheet
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
        .task {
            locationManager.requestWhenInUseAuthorization()
            deviceStatus.refreshStorage()
            cameraEngine.volumeShutterMonitor.onVolumeShutterPressed = {
                cameraEngine.triggerShutter(
                    location: locationManager.latestLocation,
                    rotationAngle: currentRotationAngle
                )
            }
            await cameraEngine.start()
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .active:
                deviceStatus.refreshBattery()
                deviceStatus.refreshStorage()
                locationManager.startUpdating()
                Task {
                    await cameraEngine.handleSceneDidBecomeActive()
                }
            case .background:
                locationManager.stopUpdating()
                Task {
                    await cameraEngine.handleSceneDidEnterBackground()
                }
            default:
                break
            }
        }
    }

    // MARK: - Viewfinder Canvas & Reticle

    @ViewBuilder
    private var viewfinderCanvas: some View {
        switch cameraEngine.authorizationState {
        case .denied, .restricted:
            permissionDeniedView
        case .notDetermined, .authorized:
            if cameraEngine.sessionState == .simulatorUnavailable {
                simulatorCanvas
            } else {
                CameraPreviewView(
                    session: cameraEngine.previewSession,
                    onFocusGesture: { devicePoint, viewPoint, lockAEAF in
                        cameraEngine.handleTapToFocus(
                            devicePoint: devicePoint,
                            viewPoint: viewPoint,
                            lockAEAF: lockAEAF
                        )
                    },
                    onRotationAngleChanged: { angle in
                        currentRotationAngle = angle
                    }
                )
                .accessibilityLabel("Live camera viewfinder. Tap to focus, press and hold to lock exposure and focus.")
            }
        }
    }

    @ViewBuilder
    private var focusReticleOverlay: some View {
        if let point = cameraEngine.focusReticlePoint {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        cameraEngine.isFocusReticleLocked ? Color.accentColor : Color.white,
                        lineWidth: cameraEngine.isFocusReticleLocked ? 2.0 : 1.5
                    )
                    .frame(width: 72, height: 72)

                Circle()
                    .fill(cameraEngine.isFocusReticleLocked ? Color.accentColor : Color.white)
                    .frame(width: 5, height: 5)
            }
            .position(point)
            .allowsHitTesting(false)
            .animation(.easeOut(duration: 0.18), value: point)
        }
    }

    private var aeafLockPill: some View {
        Button {
            cameraEngine.unlockAEAF()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "lock.fill")
                    .font(.caption2)
                Text("AE/AF LOCK · TAP TO UNLOCK")
                    .font(.caption2.monospaced().weight(.bold))
            }
            .foregroundStyle(.black)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Color.accentColor, in: Capsule())
        }
        .accessibilityLabel("Unlock AE and AF lock")
    }

    // MARK: - Top HUD

    private var topHUD: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                // Brand + live status
                HStack(spacing: 6) {
                    Circle()
                        .fill(statusIndicatorColor)
                        .frame(width: 7, height: 7)
                    Text("NOCTURNE")
                        .font(.caption2.weight(.bold))
                        .tracking(1.3)
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())

                // Capture format selector menu
                formatMenu

                Spacer(minLength: 4)

                // Battery + Storage + Thermal strip
                HStack(spacing: 8) {
                    Label("\(deviceStatus.batteryPercent)%", systemImage: deviceStatus.isCharging ? "battery.100.bolt" : "battery.75")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(deviceStatus.batteryPercent <= 15 ? .red : .white.opacity(0.85))

                    Text(deviceStatus.formattedStorage)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.75))

                    Text(thermalMonitor.level.displayLabel)
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(thermalTint)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
            }

            // Live exposure telemetry strip
            HStack(spacing: 10) {
                hudMetric(
                    label: "ISO",
                    value: ExposureFormatter.formatISO(
                        cameraEngine.controls.isoMode == .manual ? cameraEngine.controls.manualISO : cameraEngine.telemetry.iso
                    ),
                    isManual: cameraEngine.controls.isoMode == .manual
                )
                hudMetric(
                    label: "SS",
                    value: ExposureFormatter.formatShutter(
                        cameraEngine.controls.shutterMode == .manual ? cameraEngine.controls.manualShutterSeconds : cameraEngine.telemetry.shutterSeconds
                    ),
                    isManual: cameraEngine.controls.shutterMode == .manual
                )
                hudMetric(
                    label: "WB",
                    value: ExposureFormatter.formatKelvin(
                        cameraEngine.controls.whiteBalanceMode == .manual ? cameraEngine.controls.whiteBalanceKelvin : cameraEngine.telemetry.whiteBalanceKelvin
                    ),
                    isManual: cameraEngine.controls.whiteBalanceMode == .manual
                )
                hudMetric(
                    label: "F",
                    value: ExposureFormatter.formatFocus(
                        cameraEngine.controls.focusMode == .auto ? cameraEngine.telemetry.lensPosition : cameraEngine.controls.manualLensPosition,
                        isInfinityLocked: cameraEngine.controls.focusMode == .infinityLock
                    ),
                    isManual: cameraEngine.controls.focusMode != .auto
                )

                if let lens = cameraEngine.activeLens {
                    Spacer(minLength: 0)
                    Text("\(lens.shortLabel) · \(lens.maxPhotoMegapixels)MP")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.75))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.black.opacity(0.6), in: Capsule())
        }
    }

    private func hudMetric(label: String, value: String, isManual: Bool) -> some View {
        HStack(spacing: 3) {
            Text(label)
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.55))
            Text(value)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(isManual ? Color.accentColor : .white)
        }
    }

    private var formatMenu: some View {
        let formats = cameraEngine.activeLens?.availableFormats ?? CaptureOutputFormat.allCases
        return Menu {
            ForEach(formats) { format in
                Button {
                    HapticsEngine.shared.buttonTap()
                    cameraEngine.selectedFormat = format
                } label: {
                    if format == cameraEngine.selectedFormat {
                        Label(format.displayName, systemImage: "checkmark")
                    } else {
                        Text(format.displayName)
                    }
                }
            }
        } label: {
            Text(cameraEngine.selectedFormat.shortLabel)
                .font(.caption2.monospaced().weight(.bold))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
        }
        .accessibilityLabel("Capture format \(cameraEngine.selectedFormat.displayName)")
    }

    // MARK: - Lens Switcher

    @ViewBuilder
    private var lensSelectorBar: some View {
        if !cameraEngine.availableLenses.isEmpty {
            HStack(spacing: 8) {
                ForEach(cameraEngine.availableLenses) { lens in
                    let isSelected = lens.id == cameraEngine.activeLens?.id
                    Button {
                        Task {
                            await cameraEngine.selectLens(lens)
                        }
                    } label: {
                        Text(lens.shortLabel)
                            .font(.caption2.monospaced().weight(.bold))
                            .foregroundStyle(isSelected ? .black : .white)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(
                                isSelected ? Color.accentColor : Color.black.opacity(0.6),
                                in: Capsule()
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(.white.opacity(isSelected ? 0 : 0.2), lineWidth: 1)
                            )
                    }
                    .accessibilityLabel("Switch to \(lens.localizedName)")
                }
            }
        }
    }

    // MARK: - Bottom Shutter Bar

    private var shutterControlBar: some View {
        HStack(alignment: .center, spacing: 20) {
            // Last captured photo thumbnail
            ZStack {
                if let thumb = cameraEngine.lastThumbnail {
                    Image(uiImage: thumb)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "photo.on.rectangle")
                        .font(.title3)
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
            .frame(width: 48, height: 48)
            .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(.white.opacity(0.25), lineWidth: 1)
            )
            .accessibilityLabel("Last captured photo preview")

            // Timer / Intervalometer trigger
            Button {
                HapticsEngine.shared.buttonTap()
                showTimerSheet = true
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: cameraEngine.intervalometer.isEnabled ? "timer.circle.fill" : "timer")
                        .font(.title3)
                    Text(timerBadgeText)
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                }
                .foregroundStyle(
                    (cameraEngine.selfTimer != .off || cameraEngine.intervalometer.isEnabled)
                    ? Color.accentColor
                    : .white.opacity(0.85)
                )
                .frame(width: 48, height: 48)
            }
            .accessibilityLabel("Self timer and intervalometer settings")

            Spacer(minLength: 0)

            // Primary Shutter Button
            Button {
                cameraEngine.triggerShutter(
                    location: locationManager.latestLocation,
                    rotationAngle: currentRotationAngle
                )
            } label: {
                ZStack {
                    Circle()
                        .strokeBorder(.white, lineWidth: 3.5)
                        .frame(width: 74, height: 74)

                    if cameraEngine.isIntervalometerRunning || cameraEngine.countdownRemaining != nil {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.red)
                            .frame(width: 28, height: 28)
                    } else {
                        Circle()
                            .fill(cameraEngine.isCapturing ? Color.accentColor : Color.white)
                            .frame(width: 60, height: 60)
                            .scaleEffect(cameraEngine.isCapturing ? 0.88 : 1.0)
                    }
                }
                .animation(.easeInOut(duration: 0.14), value: cameraEngine.isCapturing)
            }
            .accessibilityLabel(
                cameraEngine.isIntervalometerRunning
                ? "Stop intervalometer capture"
                : "Capture photo"
            )

            Spacer(minLength: 0)

            // Quick Infinity Focus Lock button
            Button {
                cameraEngine.toggleInfinityLock()
            } label: {
                VStack(spacing: 2) {
                    Text("∞")
                        .font(.title2.weight(.bold))
                    Text("INF")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                }
                .foregroundStyle(
                    cameraEngine.controls.focusMode == .infinityLock ? Color.accentColor : .white.opacity(0.85)
                )
                .frame(width: 48, height: 48)
            }
            .accessibilityLabel("Toggle infinity focus lock")

            // Toggle Pro Manual Drawer
            Button {
                HapticsEngine.shared.buttonTap()
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    showManualDrawer.toggle()
                }
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.title3)
                    Text("PRO")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                }
                .foregroundStyle(showManualDrawer ? Color.accentColor : .white.opacity(0.85))
                .frame(width: 48, height: 48)
            }
            .accessibilityLabel("Toggle manual controls drawer")
        }
        .padding(.horizontal, 6)
        .padding(.bottom, 4)
    }

    private var timerBadgeText: String {
        if cameraEngine.isIntervalometerRunning {
            return "#\(cameraEngine.intervalometerShotCount)"
        }
        if cameraEngine.intervalometer.isEnabled {
            return "\(Int(cameraEngine.intervalometer.clampedInterval))s×"
        }
        return cameraEngine.selfTimer.label.uppercased()
    }

    // MARK: - Timer & Intervalometer Sheet

    private var timerAndIntervalometerSheet: some View {
        NavigationStack {
            Form {
                Section("Self-Timer") {
                    Picker("Delay", selection: Binding(
                        get: { cameraEngine.selfTimer },
                        set: { cameraEngine.selfTimer = $0 }
                    )) {
                        ForEach(SelfTimerOption.allCases) { option in
                            Text(option.label).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("Intervalometer") {
                    Toggle("Enable Intervalometer", isOn: Binding(
                        get: { cameraEngine.intervalometer.isEnabled },
                        set: { cameraEngine.intervalometer.isEnabled = $0 }
                    ))

                    if cameraEngine.intervalometer.isEnabled {
                        Stepper(
                            "Interval: \(Int(cameraEngine.intervalometer.intervalSeconds)) s",
                            value: Binding(
                                get: { cameraEngine.intervalometer.intervalSeconds },
                                set: { cameraEngine.intervalometer.intervalSeconds = $0 }
                            ),
                            in: 2...120,
                            step: 1
                        )

                        Stepper(
                            cameraEngine.intervalometer.totalShots == 0
                            ? "Shots: Unlimited"
                            : "Shots: \(cameraEngine.intervalometer.totalShots)",
                            value: Binding(
                                get: { cameraEngine.intervalometer.totalShots },
                                set: { cameraEngine.intervalometer.totalShots = $0 }
                            ),
                            in: 0...500,
                            step: 5
                        )
                    }
                }

                Section("Metadata") {
                    Toggle("Embed GPS Location in EXIF", isOn: Binding(
                        get: { cameraEngine.locationTaggingEnabled },
                        set: { cameraEngine.locationTaggingEnabled = $0 }
                    ))
                }
            }
            .navigationTitle("Shutter & Timer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showTimerSheet = false }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Banners & Fallbacks

    @ViewBuilder
    private var statusBanners: some View {
        if let warning = thermalMonitor.warningMessage {
            statusBanner(icon: "thermometer.high", text: warning, tint: .orange)
        }
        if case .interrupted(let reason) = cameraEngine.sessionState {
            statusBanner(icon: "pause.circle.fill", text: reason.displayMessage, tint: .yellow)
        }
        if case .failed(let message) = cameraEngine.sessionState {
            errorBanner(message: message)
        }
    }

    private func countdownOverlay(seconds: Int) -> some View {
        Text("\(seconds)")
            .font(.system(size: 88, weight: .bold, design: .rounded))
            .foregroundStyle(Color.accentColor)
            .shadow(color: .black.opacity(0.8), radius: 12)
            .allowsHitTesting(false)
    }

    private func toastPill(_ message: String) -> some View {
        Text(message)
            .font(.caption.weight(.medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(.black.opacity(0.82), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 1))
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
            Text("Nocturne Pro Camera")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
            Text("iOS Simulator does not expose physical camera hardware. Sideload Nocturne.ipa onto an iPhone for live manual RAW/ProRAW capture.")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.72))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            LinearGradient(
                colors: [Color(red: 0.03, green: 0.05, blue: 0.12), Color.black],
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
        .padding(.vertical, 8)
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
                Task { await cameraEngine.start() }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(Color.accentColor)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.red.opacity(0.5), lineWidth: 1)
        )
    }

    private var statusIndicatorColor: Color {
        switch cameraEngine.sessionState {
        case .running: .green
        case .configuring: .orange
        case .interrupted: .yellow
        case .failed: .red
        case .idle, .simulatorUnavailable: .gray
        }
    }

    private var thermalTint: Color {
        switch thermalMonitor.level {
        case .nominal: .white.opacity(0.85)
        case .fair: .yellow
        case .serious: .orange
        case .critical: .red
        }
    }
}
