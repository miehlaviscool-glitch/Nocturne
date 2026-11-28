import SwiftUI

enum ManualDialTab: String, CaseIterable, Identifiable {
    case iso = "ISO"
    case shutter = "SS"
    case focus = "FOCUS"
    case whiteBalance = "WB"
    case exposureBias = "EV"

    var id: String { rawValue }
}

struct ManualControlsDrawer: View {
    let cameraEngine: CameraEngine
    let theme: NocturneTheme
    @State private var selectedTab: ManualDialTab = .iso

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                ForEach(ManualDialTab.allCases) { tab in
                    tabButton(tab)
                }

                Spacer(minLength: 4)

                Button {
                    cameraEngine.resetAllToAuto()
                } label: {
                    Text("AUTO")
                        .font(.caption2.monospaced().weight(.bold))
                        .foregroundStyle(theme.primaryText.opacity(0.85))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(theme.primaryText.opacity(0.12), in: Capsule())
                }
                .accessibilityLabel("Reset all exposure, focus, and white balance controls to Auto")
            }

            activeParameterEditor
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(theme.hudBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(theme.hudBorder, lineWidth: 1)
        )
    }

    private func tabButton(_ tab: ManualDialTab) -> some View {
        let isSelected = selectedTab == tab
        let isManual = isParameterManual(tab)

        return Button {
            HapticsEngine.shared.buttonTap()
            selectedTab = tab
        } label: {
            VStack(spacing: 2) {
                Text(tab.rawValue)
                    .font(.caption2.monospaced().weight(.bold))
                    .foregroundStyle(isSelected ? Color.black : (isManual ? theme.accent : theme.secondaryText))
                Text(shortValue(for: tab))
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(isSelected ? Color.black.opacity(0.85) : theme.primaryText)
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                isSelected ? theme.accent : theme.primaryText.opacity(0.08),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
        }
        .accessibilityLabel("\(tab.rawValue) \(shortValue(for: tab))")
    }

    @ViewBuilder
    private var activeParameterEditor: some View {
        let lens = cameraEngine.activeLens

        switch selectedTab {
        case .iso:
            let minISO = Double(lens?.minISO ?? 32)
            let maxISO = Double(lens?.maxISO ?? 3200)
            let currentISO = cameraEngine.controls.isoMode == .manual
                ? Double(cameraEngine.controls.manualISO)
                : Double(cameraEngine.telemetry.iso)

            VStack(spacing: 6) {
                parameterHeader(
                    title: "ISO Sensitivity",
                    value: "ISO \(ExposureFormatter.formatISO(Float(currentISO)))",
                    isManual: cameraEngine.controls.isoMode == .manual,
                    onToggleAuto: {
                        cameraEngine.setISOMode(cameraEngine.controls.isoMode == .manual ? .auto : .manual)
                    }
                )
                ProControlDial(
                    normalizedValue: ExposureFormatter.normalizedLog(value: currentISO, min: minISO, max: maxISO),
                    tickCount: 52,
                    accentColor: theme.accent,
                    accessibilityTitle: "ISO Dial",
                    accessibilityValueText: "ISO \(ExposureFormatter.formatISO(Float(currentISO)))"
                ) { norm in
                    let iso = ExposureFormatter.logValue(normalized: norm, min: minISO, max: maxISO)
                    cameraEngine.setManualISO(Float(iso))
                }
            }

        case .shutter:
            let minS = lens?.minExposureSeconds ?? (1.0 / 8000.0)
            let maxS = lens?.maxExposureSeconds ?? 1.0
            let currentS = cameraEngine.controls.shutterMode == .manual
                ? cameraEngine.controls.manualShutterSeconds
                : cameraEngine.telemetry.shutterSeconds

            VStack(spacing: 6) {
                parameterHeader(
                    title: "Shutter Speed (Max \(ExposureFormatter.formatShutter(maxS)))",
                    value: ExposureFormatter.formatShutter(currentS),
                    isManual: cameraEngine.controls.shutterMode == .manual,
                    onToggleAuto: {
                        cameraEngine.setShutterMode(cameraEngine.controls.shutterMode == .manual ? .auto : .manual)
                    }
                )
                ProControlDial(
                    normalizedValue: ExposureFormatter.normalizedLog(value: currentS, min: minS, max: maxS),
                    tickCount: 60,
                    accentColor: theme.accent,
                    accessibilityTitle: "Shutter Speed Dial",
                    accessibilityValueText: ExposureFormatter.formatShutter(currentS)
                ) { norm in
                    let seconds = ExposureFormatter.logValue(normalized: norm, min: minS, max: maxS)
                    cameraEngine.setManualShutter(seconds)
                }
            }

        case .focus:
            let currentPos = cameraEngine.controls.focusMode == .auto
                ? cameraEngine.telemetry.lensPosition
                : cameraEngine.controls.manualLensPosition
            let isInfinity = cameraEngine.controls.focusMode == .infinityLock

            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    Text("Focus")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(theme.secondaryText)
                    Text(ExposureFormatter.formatFocus(currentPos, isInfinityLocked: isInfinity))
                        .font(.caption.monospaced().weight(.bold))
                        .foregroundStyle(theme.accent)
                    Spacer()

                    Button {
                        cameraEngine.toggleInfinityLock()
                    } label: {
                        Text("∞ INF LOCK")
                            .font(.caption2.monospaced().weight(.bold))
                            .foregroundStyle(isInfinity ? .black : theme.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                isInfinity ? theme.accent : theme.accent.opacity(0.18),
                                in: Capsule()
                            )
                    }
                    .accessibilityLabel("Infinity focus lock")

                    autoManualToggle(isManual: cameraEngine.controls.focusMode != .auto) {
                        cameraEngine.setFocusMode(cameraEngine.controls.focusMode == .auto ? .manual : .auto)
                    }
                }

                ProControlDial(
                    normalizedValue: Double(currentPos),
                    tickCount: 50,
                    accentColor: theme.accent,
                    accessibilityTitle: "Manual Focus Dial",
                    accessibilityValueText: ExposureFormatter.formatFocus(currentPos, isInfinityLocked: isInfinity)
                ) { norm in
                    cameraEngine.setManualFocus(Float(norm))
                }
            }

        case .whiteBalance:
            let kelvin = cameraEngine.controls.whiteBalanceMode == .manual
                ? cameraEngine.controls.whiteBalanceKelvin
                : cameraEngine.telemetry.whiteBalanceKelvin
            let tint = cameraEngine.controls.whiteBalanceMode == .manual
                ? cameraEngine.controls.whiteBalanceTint
                : cameraEngine.telemetry.whiteBalanceTint

            VStack(spacing: 6) {
                parameterHeader(
                    title: "White Balance",
                    value: "\(ExposureFormatter.formatKelvin(kelvin)) · T\(Int(tint.rounded()))",
                    isManual: cameraEngine.controls.whiteBalanceMode == .manual,
                    onToggleAuto: {
                        cameraEngine.setWhiteBalanceMode(
                            cameraEngine.controls.whiteBalanceMode == .manual ? .auto : .manual
                        )
                    }
                )
                ProControlDial(
                    normalizedValue: Double(
                        (kelvin - WhiteBalanceMath.minKelvin)
                        / (WhiteBalanceMath.maxKelvin - WhiteBalanceMath.minKelvin)
                    ),
                    tickCount: 56,
                    accentColor: theme.accent,
                    accessibilityTitle: "White Balance Kelvin Dial",
                    accessibilityValueText: ExposureFormatter.formatKelvin(kelvin)
                ) { norm in
                    let k = WhiteBalanceMath.minKelvin
                        + Float(norm) * (WhiteBalanceMath.maxKelvin - WhiteBalanceMath.minKelvin)
                    cameraEngine.setWhiteBalance(kelvin: k)
                }

                HStack(spacing: 8) {
                    Text("TINT")
                        .font(.caption2.monospaced())
                        .foregroundStyle(theme.secondaryText)
                    Slider(
                        value: Binding(
                            get: { Double(tint) },
                            set: { cameraEngine.setWhiteBalance(tint: Float($0)) }
                        ),
                        in: Double(WhiteBalanceMath.minTint)...Double(WhiteBalanceMath.maxTint)
                    )
                    .tint(theme.accent)
                    Text(String(format: "%+.0f", tint))
                        .font(.caption2.monospaced())
                        .foregroundStyle(theme.primaryText)
                        .frame(width: 34, alignment: .trailing)
                }
            }

        case .exposureBias:
            let minEV = Double(lens?.minExposureBias ?? -4)
            let maxEV = Double(lens?.maxExposureBias ?? 4)
            let currentEV = Double(cameraEngine.controls.exposureBiasEV)
            let span = max(0.1, maxEV - minEV)

            VStack(spacing: 6) {
                HStack {
                    Text("Exposure Compensation")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(theme.secondaryText)
                    Spacer()
                    Text(ExposureFormatter.formatEV(Float(currentEV)))
                        .font(.caption.monospaced().weight(.bold))
                        .foregroundStyle(theme.accent)
                    Button("0 EV") {
                        HapticsEngine.shared.buttonTap()
                        cameraEngine.setExposureBias(0)
                    }
                    .font(.caption2.monospaced().weight(.semibold))
                    .foregroundStyle(theme.primaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(theme.primaryText.opacity(0.12), in: Capsule())
                }

                ProControlDial(
                    normalizedValue: (currentEV - minEV) / span,
                    tickCount: 48,
                    accentColor: theme.accent,
                    accessibilityTitle: "Exposure Compensation Dial",
                    accessibilityValueText: ExposureFormatter.formatEV(Float(currentEV))
                ) { norm in
                    let ev = minEV + norm * span
                    cameraEngine.setExposureBias(Float(ev))
                }
            }
        }
    }

    private func parameterHeader(
        title: String,
        value: String,
        isManual: Bool,
        onToggleAuto: @escaping () -> Void
    ) -> some View {
        HStack {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(theme.secondaryText)
            Spacer()
            Text(value)
                .font(.caption.monospaced().weight(.bold))
                .foregroundStyle(isManual ? theme.accent : theme.primaryText)
            autoManualToggle(isManual: isManual, action: onToggleAuto)
        }
    }

    private func autoManualToggle(isManual: Bool, action: @escaping () -> Void) -> some View {
        Button {
            HapticsEngine.shared.buttonTap()
            action()
        } label: {
            Text(isManual ? "M" : "A")
                .font(.caption2.monospaced().weight(.bold))
                .foregroundStyle(isManual ? .black : theme.primaryText)
                .frame(width: 24, height: 22)
                .background(
                    isManual ? theme.accent : theme.primaryText.opacity(0.18),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
        }
        .accessibilityLabel(isManual ? "Manual mode active, tap for Auto" : "Auto mode active, tap for Manual")
    }

    private func isParameterManual(_ tab: ManualDialTab) -> Bool {
        switch tab {
        case .iso: cameraEngine.controls.isoMode == .manual
        case .shutter: cameraEngine.controls.shutterMode == .manual
        case .focus: cameraEngine.controls.focusMode != .auto
        case .whiteBalance: cameraEngine.controls.whiteBalanceMode == .manual
        case .exposureBias: abs(cameraEngine.controls.exposureBiasEV) >= 0.05
        }
    }

    private func shortValue(for tab: ManualDialTab) -> String {
        switch tab {
        case .iso:
            let val = cameraEngine.controls.isoMode == .manual
                ? cameraEngine.controls.manualISO
                : cameraEngine.telemetry.iso
            return ExposureFormatter.formatISO(val)
        case .shutter:
            let val = cameraEngine.controls.shutterMode == .manual
                ? cameraEngine.controls.manualShutterSeconds
                : cameraEngine.telemetry.shutterSeconds
            return ExposureFormatter.formatShutter(val)
        case .focus:
            let pos = cameraEngine.controls.focusMode == .auto
                ? cameraEngine.telemetry.lensPosition
                : cameraEngine.controls.manualLensPosition
            return ExposureFormatter.formatFocus(pos, isInfinityLocked: cameraEngine.controls.focusMode == .infinityLock)
        case .whiteBalance:
            let k = cameraEngine.controls.whiteBalanceMode == .manual
                ? cameraEngine.controls.whiteBalanceKelvin
                : cameraEngine.telemetry.whiteBalanceKelvin
            return ExposureFormatter.formatKelvin(k)
        case .exposureBias:
            return String(format: "%+.1f", cameraEngine.controls.exposureBiasEV)
        }
    }
}
