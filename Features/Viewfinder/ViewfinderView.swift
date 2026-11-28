import SwiftUI
import UIKit

struct ViewfinderView: View {
    let cameraEngine: CameraEngine
    let thermalMonitor: ThermalMonitor
    let deviceStatus: DeviceStatusMonitor
    let locationManager: LocationTagManager
    let motionMonitor: MotionStabilityMonitor
    let theme: NocturneTheme
    let presetStore: PresetStore
    let settingsStore: AppSettingsStore
    let galleryStore: SessionGalleryStore

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    @State private var showManualDrawer = false
    @State private var showTimerSheet = false
    @State private var showSkyPlanner = false
    @State private var showARSkyOverlay = false
    @State private var showSettings = false
    @State private var showGallery = false
    @State private var showOnboarding = false
    @State private var editingPreset: CapturePreset?
    @State private var showEclipseSafetyWarning = false
    @State private var eclipseSafetyAcknowledged = false
    @State private var selectedNDStops: SimulatedNDStops = .nd16
    @State private var starTrailsCometMode: Bool = false
    @State private var currentRotationAngle: CGFloat = 90

    private var effectiveLatitude: Double {
        locationManager.latestLocation?.latitude ?? 37.7749
    }

    private var effectiveLongitude: Double {
        locationManager.latestLocation?.longitude ?? -122.4194
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Hidden MPVolumeView for physical volume-button shutter capture
            HiddenVolumeButtonView(monitor: cameraEngine.volumeShutterMonitor)
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)

            viewfinderCanvas
                .ignoresSafeArea()

            // GPU Focus Peaking + Zebra Stripes live overlay
            if let aidsOverlay = cameraEngine.aidsOverlayImage {
                Image(decorative: aidsOverlay, scale: 1.0)
                    .resizable()
                    .scaledToFill()
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            // Composition grid (Rule of Thirds / Golden Ratio / Crosshair)
            CompositionGridOverlay(
                gridType: cameraEngine.aidsConfig.gridType,
                lineColor: theme.primaryText.opacity(0.24)
            )
            .ignoresSafeArea()

            // Live AR Sky Overlay (Sun, Moon, Milky Way Core + sky paths)
            if showARSkyOverlay {
                ARSkyOverlayView(
                    latitude: effectiveLatitude,
                    longitude: effectiveLongitude,
                    headingDegrees: locationManager.latestHeadingDegrees ?? 180.0,
                    cameraAltitudeDegrees: motionMonitor.altitudeDegrees,
                    lensKind: cameraEngine.activeLens?.deviceKind,
                    theme: theme
                )
                .ignoresSafeArea()
            }

            // Digital Horizon Level
            if cameraEngine.aidsConfig.showHorizonLevel {
                DigitalHorizonLevelOverlay(monitor: motionMonitor, theme: theme)
            }

            // ISS / Satellite Pass Guidance Overlay
            if presetStore.selectedPreset.specialBehavior == .issGuidance {
                ISSGuidanceOverlay(theme: theme)
            }

            focusReticleOverlay
                .ignoresSafeArea()

            if let countdown = cameraEngine.countdownRemaining {
                countdownOverlay(seconds: countdown)
            }

            if showEclipseSafetyWarning {
                EclipseSafetyWarningModal(
                    theme: theme,
                    onAcknowledge: {
                        eclipseSafetyAcknowledged = true
                        showEclipseSafetyWarning = false
                    },
                    onCancel: {
                        showEclipseSafetyWarning = false
                        selectAndApplyPreset(PresetCatalog.standardPro)
                    }
                )
                .zIndex(30)
            }

            if cameraEngine.stackingProgress.isActive {
                StackingProgressOverlay(
                    progress: cameraEngine.stackingProgress,
                    theme: theme,
                    onConfirmDarkFrame: { cameraEngine.confirmDarkFrameReady() },
                    onSkipDarkFrame: { cameraEngine.skipDarkFrame() },
                    onFinishEarly: { cameraEngine.finishStackEarly() },
                    onCancel: { cameraEngine.cancelStacking() }
                )
                .zIndex(20)
            }

            VStack(spacing: 8) {
                topHUD
                aidsToolbarRow
                statusBanners

                // Histogram + Focus Loupe row
                HStack(alignment: .top) {
                    if cameraEngine.aidsConfig.showHistogram {
                        LiveHistogramView(histogram: cameraEngine.liveHistogram, theme: theme)
                    }
                    Spacer()
                    if cameraEngine.aidsConfig.focusLoupeEnabled {
                        FocusLoupeOverlay(
                            loupeImage: cameraEngine.focusLoupeImage,
                            theme: theme,
                            onDismiss: {
                                cameraEngine.aidsConfig.focusLoupeEnabled = false
                            }
                        )
                    }
                }

                if cameraEngine.isFocusReticleLocked {
                    aeafLockPill
                }

                Spacer()

                if let toast = cameraEngine.captureToastMessage {
                    toastPill(toast)
                }

                if presetStore.selectedPreset.id != PresetCatalog.standardPro.id {
                    PresetContextBar(
                        preset: presetStore.selectedPreset,
                        tripodState: motionMonitor.tripodState,
                        cameraEngine: cameraEngine,
                        latitude: effectiveLatitude,
                        longitude: effectiveLongitude,
                        theme: theme,
                        selectedNDStops: $selectedNDStops,
                        starTrailsCometMode: $starTrailsCometMode,
                        onOpenEditor: {
                            editingPreset = presetStore.selectedPreset
                        },
                        onOpenSkyPlanner: {
                            showSkyPlanner = true
                        },
                        onApplyOptionsChanged: {
                            selectAndApplyPreset(presetStore.selectedPreset)
                        }
                    )
                }

                lensSelectorBar

                if showManualDrawer {
                    ManualControlsDrawer(cameraEngine: cameraEngine, theme: theme)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                PresetCarouselView(
                    presets: presetStore.allPresets,
                    selectedID: presetStore.selectedPresetID,
                    theme: theme,
                    onSelect: { preset in
                        selectAndApplyPreset(preset)
                    },
                    onCustomize: { preset in
                        editingPreset = preset
                    }
                )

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
        .sheet(item: $editingPreset) { preset in
            PresetEditorSheet(basePreset: preset, presetStore: presetStore) { saved in
                selectAndApplyPreset(saved)
            }
        }
        .sheet(isPresented: $showSkyPlanner) {
            SkyPlannerView(
                latitude: effectiveLatitude,
                longitude: effectiveLongitude,
                hasGPSFix: locationManager.latestLocation != nil,
                theme: theme
            )
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(
                settingsStore: settingsStore,
                cameraEngine: cameraEngine,
                theme: theme,
                onReplayOnboarding: {
                    showOnboarding = true
                }
            )
        }
        .sheet(isPresented: $showGallery) {
            SessionGalleryView(store: galleryStore, theme: theme)
        }
        .fullScreenCover(isPresented: $showOnboarding) {
            OnboardingView(theme: theme) {
                settingsStore.data.hasCompletedOnboarding = true
                showOnboarding = false
            }
        }
        .task {
            settingsStore.apply(to: cameraEngine, theme: theme)
            if !settingsStore.data.hasCompletedOnboarding {
                showOnboarding = true
            }
            cameraEngine.onCaptureLogged = { event, thumb in
                guard settingsStore.data.saveSessionHistory else { return }
                galleryStore.recordCapture(
                    presetName: event.presetName,
                    modeLabel: event.modeLabel,
                    lensName: event.lensName,
                    iso: event.iso,
                    shutterSeconds: event.shutterSeconds,
                    framesCaptured: event.framesCaptured,
                    framesAccepted: event.framesAccepted,
                    framesRejectedLucky: event.framesRejectedLucky,
                    formatLabel: event.formatLabel,
                    exported16BitTIFF: event.exported16BitTIFF,
                    exportedTimelapse: event.exportedTimelapse,
                    photoAssetID: event.photoAssetID,
                    thumbnail: thumb
                )
            }
            locationManager.requestWhenInUseAuthorization()
            deviceStatus.refreshStorage()
            motionMonitor.start()
            cameraEngine.volumeShutterMonitor.onVolumeShutterPressed = {
                cameraEngine.triggerShutter(
                    location: locationManager.latestLocation,
                    rotationAngle: currentRotationAngle,
                    thermalLevel: thermalMonitor.level,
                    presetName: presetStore.selectedPreset.name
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
                motionMonitor.start()
                theme.reapplyBrightnessIfNeeded()
                Task {
                    await cameraEngine.handleSceneDidBecomeActive()
                }
            case .background:
                locationManager.stopUpdating()
                motionMonitor.stop()
                theme.restoreBrightnessIfNeeded()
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
                        motionMonitor.interfaceRotationAngle = Double(angle)
                        cameraEngine.updateVideoRotationAngle(angle)
                    }
                )
                .colorMultiply(theme.isRedNightMode ? Color(red: 1.0, green: 0.22, blue: 0.22) : .white)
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
                        cameraEngine.isFocusReticleLocked ? theme.accent : theme.primaryText,
                        lineWidth: cameraEngine.isFocusReticleLocked ? 2.0 : 1.5
                    )
                    .frame(width: 72, height: 72)

                Circle()
                    .fill(cameraEngine.isFocusReticleLocked ? theme.accent : theme.primaryText)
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
            .background(theme.accent, in: Capsule())
        }
        .accessibilityLabel("Unlock AE and AF lock")
    }

    // MARK: - Top HUD & Viewfinder Aids Row

    private var topHUD: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                // Brand + live dot
                HStack(spacing: 5) {
                    Circle()
                        .fill(statusIndicatorColor)
                        .frame(width: 7, height: 7)
                    Text("NOCTURNE")
                        .font(.caption2.weight(.bold))
                        .tracking(1.2)
                        .foregroundStyle(theme.primaryText)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(theme.hudBackground, in: Capsule())

                formatMenu

                // Handheld vs Tripod indicator
                tripodBadge

                Spacer(minLength: 2)

                // Battery + Storage + Thermal
                HStack(spacing: 7) {
                    Text("\(deviceStatus.batteryPercent)%")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(deviceStatus.batteryPercent <= 15 ? .red : theme.primaryText)

                    Text(deviceStatus.formattedStorage)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(theme.secondaryText)

                    Text(thermalMonitor.level.displayLabel)
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(thermalTint)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(theme.hudBackground, in: Capsule())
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
                        .foregroundStyle(theme.secondaryText)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(theme.hudBackground, in: Capsule())
        }
    }

    private var aidsToolbarRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                aidChip(
                    title: "SET",
                    icon: "gearshape.fill",
                    isActive: showSettings
                ) {
                    HapticsEngine.shared.buttonTap()
                    showSettings = true
                }

                aidChip(
                    title: "SKY",
                    icon: "moon.stars.fill",
                    isActive: showSkyPlanner
                ) {
                    HapticsEngine.shared.buttonTap()
                    showSkyPlanner = true
                }

                aidChip(
                    title: "AR",
                    icon: "scope",
                    isActive: showARSkyOverlay
                ) {
                    HapticsEngine.shared.buttonTap()
                    showARSkyOverlay.toggle()
                }

                aidChip(
                    title: stackModeQuickLabel,
                    icon: "square.stack.3d.up.fill",
                    isActive: cameraEngine.stackingConfig.mode != .singleFrame
                ) {
                    HapticsEngine.shared.buttonTap()
                    cycleQuickStackMode()
                }

                aidChip(
                    title: "RED",
                    icon: "eye.fill",
                    isActive: theme.isRedNightMode
                ) {
                    HapticsEngine.shared.buttonTap()
                    theme.isRedNightMode.toggle()
                    cameraEngine.aidsConfig.redNightModeEnabled = theme.isRedNightMode
                }

                aidChip(
                    title: "HIST",
                    icon: "chart.bar.fill",
                    isActive: cameraEngine.aidsConfig.showHistogram
                ) {
                    HapticsEngine.shared.buttonTap()
                    cameraEngine.aidsConfig.showHistogram.toggle()
                }

                aidChip(
                    title: "PEAK",
                    icon: "viewfinder",
                    isActive: cameraEngine.aidsConfig.focusPeakingEnabled
                ) {
                    HapticsEngine.shared.buttonTap()
                    cameraEngine.aidsConfig.focusPeakingEnabled.toggle()
                }

                aidChip(
                    title: "ZEBRA",
                    icon: "line.diagonal",
                    isActive: cameraEngine.aidsConfig.zebrasEnabled
                ) {
                    HapticsEngine.shared.buttonTap()
                    cameraEngine.aidsConfig.zebrasEnabled.toggle()
                }

                aidChip(
                    title: "LOUPE",
                    icon: "plus.magnifyingglass",
                    isActive: cameraEngine.aidsConfig.focusLoupeEnabled
                ) {
                    HapticsEngine.shared.buttonTap()
                    cameraEngine.aidsConfig.focusLoupeEnabled.toggle()
                }

                aidChip(
                    title: "LEVEL",
                    icon: "level",
                    isActive: cameraEngine.aidsConfig.showHorizonLevel
                ) {
                    HapticsEngine.shared.buttonTap()
                    cameraEngine.aidsConfig.showHorizonLevel.toggle()
                }

                aidChip(
                    title: cameraEngine.aidsConfig.gridType.rawValue.uppercased(),
                    icon: "grid",
                    isActive: cameraEngine.aidsConfig.gridType != .off
                ) {
                    HapticsEngine.shared.buttonTap()
                    let all = GridOverlayType.allCases
                    if let idx = all.firstIndex(of: cameraEngine.aidsConfig.gridType) {
                        cameraEngine.aidsConfig.gridType = all[(idx + 1) % all.count]
                    }
                }
            }
        }
    }

    private func aidChip(title: String, icon: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 9, weight: .bold))
                Text(title)
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
            }
            .foregroundStyle(isActive ? Color.black : theme.primaryText.opacity(0.85))
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                isActive ? theme.accent : theme.hudBackground,
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(isActive ? Color.clear : theme.hudBorder, lineWidth: 1)
            )
        }
        .accessibilityLabel("\(title) \(isActive ? "enabled" : "disabled")")
    }

    private var tripodBadge: some View {
        let state = motionMonitor.tripodState
        let tint: Color = switch state {
        case .tripodLocked: theme.positiveTint
        case .stabilizing: theme.warningTint
        case .handheld: theme.secondaryText
        }

        return HStack(spacing: 4) {
            Image(systemName: state.isTripodStable ? "camera.metering.center.weighted" : "hand.raised.fill")
                .font(.system(size: 9, weight: .bold))
            Text(state.rawValue)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(theme.hudBackground, in: Capsule())
        .accessibilityLabel("Stability mode \(state.rawValue)")
    }

    private func hudMetric(label: String, value: String, isManual: Bool) -> some View {
        HStack(spacing: 3) {
            Text(label)
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundStyle(theme.secondaryText)
            Text(value)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(isManual ? theme.accent : theme.primaryText)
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
                .foregroundStyle(theme.accent)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(theme.hudBackground, in: Capsule())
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
                        Task { await cameraEngine.selectLens(lens) }
                    } label: {
                        Text(lens.shortLabel)
                            .font(.caption2.monospaced().weight(.bold))
                            .foregroundStyle(isSelected ? .black : theme.primaryText)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(
                                isSelected ? theme.accent : theme.hudBackground,
                                in: Capsule()
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(theme.hudBorder, lineWidth: isSelected ? 0 : 1)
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
            Button {
                HapticsEngine.shared.buttonTap()
                showGallery = true
            } label: {
                ZStack {
                    if let thumb = cameraEngine.lastThumbnail
                        ?? galleryStore.records.first.flatMap({ galleryStore.thumbnailImage(for: $0) }) {
                        Image(uiImage: thumb)
                            .resizable()
                            .scaledToFill()
                            .colorMultiply(theme.isRedNightMode ? Color(red: 1.0, green: 0.25, blue: 0.25) : .white)
                    } else {
                        Image(systemName: "photo.on.rectangle")
                            .font(.title3)
                            .foregroundStyle(theme.secondaryText)
                    }
                }
                .frame(width: 48, height: 48)
                .background(theme.hudBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(theme.hudBorder, lineWidth: 1)
                )
            }
            .accessibilityLabel("Open capture session gallery")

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
                    ? theme.accent
                    : theme.primaryText.opacity(0.85)
                )
                .frame(width: 48, height: 48)
            }
            .accessibilityLabel("Self timer and intervalometer settings")

            Spacer(minLength: 0)

            Button {
                cameraEngine.triggerShutter(
                    location: locationManager.latestLocation,
                    rotationAngle: currentRotationAngle,
                    thermalLevel: thermalMonitor.level,
                    presetName: presetStore.selectedPreset.name
                )
            } label: {
                ZStack {
                    Circle()
                        .strokeBorder(theme.primaryText, lineWidth: 3.5)
                        .frame(width: 74, height: 74)

                    if cameraEngine.isIntervalometerRunning || cameraEngine.countdownRemaining != nil || cameraEngine.isLightningArmed {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.red)
                            .frame(width: 28, height: 28)
                    } else {
                        Circle()
                            .fill(cameraEngine.isCapturing ? theme.accent : theme.primaryText)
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
                    cameraEngine.controls.focusMode == .infinityLock ? theme.accent : theme.primaryText.opacity(0.85)
                )
                .frame(width: 48, height: 48)
            }
            .accessibilityLabel("Toggle infinity focus lock")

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
                .foregroundStyle(showManualDrawer ? theme.accent : theme.primaryText.opacity(0.85))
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
            statusBanner(icon: "thermometer.high", text: warning, tint: theme.warningTint)
        }
        if case .interrupted(let reason) = cameraEngine.sessionState {
            statusBanner(icon: "pause.circle.fill", text: reason.displayMessage, tint: theme.warningTint)
        }
        if case .failed(let message) = cameraEngine.sessionState {
            errorBanner(message: message)
        }
    }

    private func countdownOverlay(seconds: Int) -> some View {
        Text("\(seconds)")
            .font(.system(size: 88, weight: .bold, design: .rounded))
            .foregroundStyle(theme.accent)
            .shadow(color: .black.opacity(0.8), radius: 12)
            .allowsHitTesting(false)
    }

    private func toastPill(_ message: String) -> some View {
        Text(message)
            .font(.caption.weight(.medium))
            .foregroundStyle(theme.primaryText)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(theme.hudBackground, in: Capsule())
            .overlay(Capsule().strokeBorder(theme.hudBorder, lineWidth: 1))
    }

    private var permissionDeniedView: some View {
        VStack(spacing: 16) {
            Image(systemName: "camera.fill")
                .font(.system(size: 44))
                .foregroundStyle(theme.accent)
            Text("Camera Access Required")
                .font(.title3.weight(.semibold))
                .foregroundStyle(theme.primaryText)
            Text("Nocturne needs access to your iPhone camera to display the live viewfinder and capture sky photography.")
                .font(.subheadline)
                .foregroundStyle(theme.secondaryText)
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
                    .background(theme.accent, in: Capsule())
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
                .foregroundStyle(theme.accent)
            Text("Nocturne Pro Camera")
                .font(.title3.weight(.semibold))
                .foregroundStyle(theme.primaryText)
            Text("iOS Simulator does not expose physical camera hardware. Sideload Nocturne.ipa onto an iPhone for live manual RAW/ProRAW capture.")
                .font(.subheadline)
                .foregroundStyle(theme.secondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            LinearGradient(
                colors: [
                    theme.isRedNightMode
                    ? Color(red: 0.14, green: 0.01, blue: 0.01)
                    : Color(red: 0.03, green: 0.05, blue: 0.12),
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
                .foregroundStyle(theme.primaryText)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(theme.hudBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
                .foregroundStyle(theme.primaryText)
            Spacer(minLength: 0)
            Button("Retry") {
                Task { await cameraEngine.start() }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(theme.accent)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(theme.hudBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.red.opacity(0.5), lineWidth: 1)
        )
    }

    private func selectAndApplyPreset(_ preset: CapturePreset) {
        presetStore.select(preset)
        if preset.requiresSafetyWarning && !eclipseSafetyAcknowledged {
            showEclipseSafetyWarning = true
        }
        Task {
            await cameraEngine.applyPreset(
                preset,
                ndStops: selectedNDStops,
                cometTrailsOverride: preset.specialBehavior == .starTrailsTimelapse ? starTrailsCometMode : nil
            )
        }
    }

    private var stackModeQuickLabel: String {
        switch cameraEngine.stackingConfig.mode {
        case .singleFrame: "1×"
        case .mean: "MEAN"
        case .median: "MED"
        case .sigmaClippedMean: "ASTRO"
        case .lightenMax: "TRAIL"
        case .cometTrails: "COMET"
        case .hdrExposureFusion: "HDR"
        }
    }

    private func cycleQuickStackMode() {
        switch cameraEngine.stackingConfig.mode {
        case .singleFrame:
            cameraEngine.stackingConfig = StackingJobConfig(
                mode: .sigmaClippedMean,
                targetFrames: 15,
                alignment: .starCentroid,
                useDarkFrame: true,
                hotPixelRemoval: true
            )
        case .sigmaClippedMean:
            cameraEngine.stackingConfig = StackingJobConfig(
                mode: .lightenMax,
                targetFrames: 25,
                alignment: .none,
                useDarkFrame: false,
                hotPixelRemoval: true
            )
        case .lightenMax:
            cameraEngine.stackingConfig = StackingJobConfig(
                mode: .hdrExposureFusion,
                targetFrames: 3,
                alignment: .translational,
                useDarkFrame: false,
                hotPixelRemoval: false
            )
        default:
            cameraEngine.stackingConfig = StackingJobConfig(
                mode: .singleFrame,
                targetFrames: 1,
                alignment: .none
            )
        }
    }

    private var statusIndicatorColor: Color {
        switch cameraEngine.sessionState {
        case .running: theme.positiveTint
        case .configuring: theme.warningTint
        case .interrupted: theme.warningTint
        case .failed: .red
        case .idle, .simulatorUnavailable: .gray
        }
    }

    private var thermalTint: Color {
        if theme.isRedNightMode {
            return thermalMonitor.level == .nominal ? theme.secondaryText : theme.primaryText
        }
        switch thermalMonitor.level {
        case .nominal: return .white.opacity(0.85)
        case .fair: return .yellow
        case .serious: return .orange
        case .critical: return .red
        }
    }
}
