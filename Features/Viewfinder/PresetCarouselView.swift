import SwiftUI

struct PresetCarouselView: View {
    let presets: [CapturePreset]
    let selectedID: String
    let theme: NocturneTheme
    let onSelect: (CapturePreset) -> Void
    let onCustomize: (CapturePreset) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(presets) { preset in
                        let isSelected = preset.id == selectedID
                        Button {
                            HapticsEngine.shared.buttonTap()
                            onSelect(preset)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: preset.symbolName)
                                    .font(.system(size: 11, weight: .semibold))
                                Text(preset.shortBadge)
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                if !preset.isBuiltIn {
                                    Image(systemName: "star.fill")
                                        .font(.system(size: 7))
                                }
                            }
                            .foregroundStyle(isSelected ? Color.black : theme.primaryText)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(
                                isSelected ? theme.accent : theme.hudBackground,
                                in: Capsule()
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(isSelected ? Color.clear : theme.hudBorder, lineWidth: 1)
                            )
                        }
                        .id(preset.id)
                        .contextMenu {
                            Button {
                                onCustomize(preset)
                            } label: {
                                Label("Customize / Save Copy", systemImage: "slider.horizontal.3")
                            }
                        }
                        .accessibilityLabel("\(preset.name) preset\(isSelected ? ", selected" : "")")
                    }
                }
                .padding(.horizontal, 2)
            }
            .onChange(of: selectedID) { _, newID in
                withAnimation(.easeInOut(duration: 0.2)) {
                    proxy.scrollTo(newID, anchor: .center)
                }
            }
        }
    }
}

/// Contextual preset guidance bar (ND stops for Silky Water, Comet toggle for Star Trails,
/// Lightning armed indicator, Tripod warning, and Preset Customize trigger).
struct PresetContextBar: View {
    let preset: CapturePreset
    let tripodState: TripodStabilityState
    let cameraEngine: CameraEngine
    let latitude: Double
    let longitude: Double
    let theme: NocturneTheme
    @Binding var selectedNDStops: SimulatedNDStops
    @Binding var starTrailsCometMode: Bool
    let onOpenEditor: () -> Void
    let onOpenSkyPlanner: () -> Void
    let onApplyOptionsChanged: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            // Main preset summary + customize button
            HStack(spacing: 8) {
                Image(systemName: preset.symbolName)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(theme.accent)

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(preset.name)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(theme.primaryText)

                        if preset.stacking.requiresTripod && !tripodState.isTripodStable {
                            Text("TRIPOD REC")
                                .font(.system(size: 8, weight: .bold, design: .monospaced))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(theme.warningTint, in: Capsule())
                        }
                    }

                    if let liveAstroLine = liveCelestialSubtitle {
                        Button(action: onOpenSkyPlanner) {
                            Text(liveAstroLine)
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(theme.accent)
                                .lineLimit(1)
                        }
                    } else if let tip = preset.guidanceTips.first {
                        Text(tip)
                            .font(.system(size: 10))
                            .foregroundStyle(theme.secondaryText)
                            .lineLimit(2)
                    }
                }

                Spacer(minLength: 4)

                Button(action: onOpenEditor) {
                    Image(systemName: "square.and.pencil")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(theme.accent)
                        .padding(7)
                        .background(theme.primaryText.opacity(0.1), in: Circle())
                }
                .accessibilityLabel("Customize \(preset.name) preset")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(theme.hudBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(theme.hudBorder, lineWidth: 1)
            )

            // Preset-specific interactive sub-bar
            if preset.specialBehavior == .silkyWaterND {
                HStack(spacing: 6) {
                    Text("SIM ND:")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(theme.secondaryText)
                    ForEach(SimulatedNDStops.allCases) { stop in
                        let active = selectedNDStops == stop
                        Button {
                            HapticsEngine.shared.buttonTap()
                            selectedNDStops = stop
                            onApplyOptionsChanged()
                        } label: {
                            Text("ND\(1 << stop.rawValue)")
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .foregroundStyle(active ? .black : theme.primaryText)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(active ? theme.accent : theme.hudBackground, in: Capsule())
                        }
                    }
                    Spacer()
                    Text("\(selectedNDStops.frameCount)f")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(theme.accent)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(theme.hudBackground, in: Capsule())
            }

            if preset.specialBehavior == .starTrailsTimelapse {
                HStack(spacing: 10) {
                    Toggle(isOn: $starTrailsCometMode) {
                        Text("Comet Fading Trails")
                            .font(.caption2.monospaced().weight(.bold))
                            .foregroundStyle(theme.primaryText)
                    }
                    .tint(theme.accent)
                    .onChange(of: starTrailsCometMode) { _, _ in
                        onApplyOptionsChanged()
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(theme.hudBackground, in: Capsule())
            }

            if preset.specialBehavior == .lightningAutoTrigger {
                HStack(spacing: 8) {
                    Circle()
                        .fill(cameraEngine.isLightningArmed ? Color.red : theme.secondaryText)
                        .frame(width: 8, height: 8)
                    Text(
                        cameraEngine.isLightningArmed
                        ? "ARMED · \(cameraEngine.lightningTriggerCount) BOLTS · Δ\(Int(cameraEngine.lightningDeltaLevel * 100))%"
                        : "TAP SHUTTER TO ARM BOLT TRIGGER"
                    )
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(cameraEngine.isLightningArmed ? theme.accent : theme.primaryText)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(theme.hudBackground, in: Capsule())
            }
        }
    }

    private var liveCelestialSubtitle: String? {
        let now = Date()
        switch preset.specialBehavior {
        case .moonSpotMeter:
            let phase = SkyEphemeris.moonPhase(date: now)
            let pos = SkyEphemeris.moonPosition(date: now, latitude: latitude, longitude: longitude)
            return String(
                format: "%@ · %d%% · ALT %+.0f° %@",
                phase.phaseName,
                phase.illuminationPercent,
                pos.altitudeDegrees,
                pos.compassDirection
            )
        case .milkyWayCore:
            let core = SkyEphemeris.galacticCorePosition(date: now, latitude: latitude, longitude: longitude)
            let report = SkyEphemeris.tonightReport(date: now, latitude: latitude, longitude: longitude)
            let riseText = report.galacticCoreEvents.rise?.formatted(date: .omitted, time: .shortened) ?? "—"
            return String(
                format: "CORE ALT %+.0f° %@ · RISE %@",
                core.altitudeDegrees,
                core.compassDirection,
                riseText
            )
        case .goldenHourCountdown:
            let report = SkyEphemeris.tonightReport(date: now, latitude: latitude, longitude: longitude)
            if let gh = report.solarEvents.goldenHourEveningStart {
                return "GOLDEN HOUR · \(countdownLabel(to: gh, from: now))"
            }
            return nil
        case .blueHourCountdown:
            let report = SkyEphemeris.tonightReport(date: now, latitude: latitude, longitude: longitude)
            if let bh = report.solarEvents.sunset {
                return "BLUE HOUR · \(countdownLabel(to: bh, from: now))"
            }
            return nil
        default:
            return nil
        }
    }

    private func countdownLabel(to target: Date, from now: Date) -> String {
        let delta = target.timeIntervalSince(now)
        if abs(delta) < 1800 {
            return "ACTIVE NOW (\(target.formatted(date: .omitted, time: .shortened)))"
        }
        if delta > 0 {
            let hrs = Int(delta) / 3600
            let mins = (Int(delta) % 3600) / 60
            return "IN \(hrs)h \(mins)m (\(target.formatted(date: .omitted, time: .shortened)))"
        }
        return target.formatted(date: .omitted, time: .shortened)
    }
}

/// Guidance reticle overlay for ISS / Satellite overhead pass alignment.
struct ISSGuidanceOverlay: View {
    let theme: NocturneTheme

    var body: some View {
        ZStack {
            Path { path in
                path.move(to: CGPoint(x: 40, y: 240))
                path.addQuadCurve(to: CGPoint(x: 340, y: 120), control: CGPoint(x: 190, y: 130))
            }
            .stroke(theme.accent.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))

            VStack(spacing: 4) {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .foregroundStyle(theme.accent)
                Text("ALIGN PASS TRAJECTORY ALONG DASHED ARC")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(theme.primaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(theme.hudBackground, in: Capsule())
            }
            .offset(y: -48)
        }
        .allowsHitTesting(false)
    }
}

/// Mandatory solar safety warning presented whenever the user activates the Eclipse preset.
struct EclipseSafetyWarningModal: View {
    let theme: NocturneTheme
    let onAcknowledge: () -> Void
    let onCancel: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.84).ignoresSafeArea()

            VStack(spacing: 16) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 48))
                    .foregroundStyle(.yellow)

                Text("SOLAR FILTER REQUIRED")
                    .font(.title3.monospaced().weight(.black))
                    .foregroundStyle(.red)

                Text("NEVER point an unfiltered iPhone lens—or look directly—at the Sun during partial or annular eclipse phases. Direct solar energy can permanently damage both your eyes and your camera sensor in seconds.")
                    .font(.subheadline)
                    .foregroundStyle(theme.primaryText)
                    .multilineTextAlignment(.center)

                Text("Attach an ISO 12312-2 certified solar filter over the rear lens before aiming at the Sun. Remove ONLY during 100% totality for the 5-bracket corona sequence.")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
                    .multilineTextAlignment(.center)

                Button(action: onAcknowledge) {
                    Text("I Have a Solar Filter / Understand")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(theme.accent, in: Capsule())
                }

                Button("Switch Back to Pro Manual", role: .cancel, action: onCancel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.secondaryText)
            }
            .padding(22)
            .background(theme.hudBackground, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Color.red.opacity(0.65), lineWidth: 1.5)
            )
            .padding(22)
        }
    }
}
