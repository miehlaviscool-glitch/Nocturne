import SwiftUI

struct SkyPlannerView: View {
    let latitude: Double
    let longitude: Double
    let hasGPSFix: Bool
    let theme: NocturneTheme

    @Environment(\.dismiss) private var dismiss
    @State private var dayOffset: Int = 0

    private var targetDate: Date {
        Calendar.current.date(byAdding: .day, value: dayOffset, to: Date()) ?? Date()
    }

    var body: some View {
        let report = SkyEphemeris.tonightReport(
            date: targetDate,
            latitude: latitude,
            longitude: longitude
        )

        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    // Date selector bar
                    datePickerStrip

                    if !hasGPSFix {
                        HStack(spacing: 8) {
                            Image(systemName: "location.slash.fill")
                                .foregroundStyle(theme.warningTint)
                            Text(String(format: "Using default coordinates (%.2f°, %.2f°). Enable Location for exact local times.", latitude, longitude))
                                .font(.caption)
                                .foregroundStyle(theme.secondaryText)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(theme.hudBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    // Tonight Hero Card: Best Shooting Window & Moon Interference
                    tonightSummaryCard(report)

                    // 24-Hour Darkness + Moon + Galactic Core Timeline
                    darknessTimelineCard(report)

                    // Sun & Twilight Events Card
                    sunEventsCard(report)

                    // Moon Card
                    moonCard(report)

                    // Milky Way Galactic Core Card
                    galacticCoreCard(report)
                }
                .padding(16)
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Tonight Sky Planner")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(theme.accent)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var datePickerStrip: some View {
        HStack(spacing: 8) {
            ForEach([0, 1, 2, 7], id: \.self) { offset in
                let active = dayOffset == offset
                Button {
                    HapticsEngine.shared.buttonTap()
                    dayOffset = offset
                } label: {
                    Text(labelForOffset(offset))
                        .font(.caption.monospaced().weight(.bold))
                        .foregroundStyle(active ? .black : theme.primaryText)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(active ? theme.accent : theme.hudBackground, in: Capsule())
                }
            }
            Spacer()
            Text(targetDate.formatted(date: .abbreviated, time: .omitted))
                .font(.caption.monospaced())
                .foregroundStyle(theme.secondaryText)
        }
    }

    private func tonightSummaryCard(_ report: TonightSkyReport) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("BEST SHOOTING WINDOW", systemImage: "sparkles")
                    .font(.caption.monospaced().weight(.bold))
                    .foregroundStyle(theme.accent)
                Spacer()
                Text("OFFLINE")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(theme.positiveTint)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(theme.positiveTint.opacity(0.15), in: Capsule())
            }

            if let start = report.bestWindowStart, let end = report.bestWindowEnd {
                Text("\(formatTime(start)) – \(formatTime(end))")
                    .font(.title2.monospaced().weight(.bold))
                    .foregroundStyle(theme.primaryText)
            } else {
                Text("No Full Astronomical Dark Window")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(theme.primaryText)
            }

            Text(report.skyConditionSummary)
                .font(.subheadline)
                .foregroundStyle(theme.secondaryText)

            Divider().overlay(theme.hudBorder)

            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("MOON INTERFERENCE")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(theme.secondaryText)
                    Text("\(report.moonInterferenceScore) / 100")
                        .font(.headline.monospaced().weight(.bold))
                        .foregroundStyle(report.moonInterferenceScore <= 25 ? theme.positiveTint : theme.warningTint)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text("MOON PHASE")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(theme.secondaryText)
                    Text("\(report.moonPhase.phaseName) (\(report.moonPhase.illuminationPercent)%)")
                        .font(.caption.monospaced().weight(.bold))
                        .foregroundStyle(theme.primaryText)
                }
            }
        }
        .padding(16)
        .background(theme.hudBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(theme.hudBorder, lineWidth: 1))
    }

    private func darknessTimelineCard(_ report: TonightSkyReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("DARKNESS & ALTITUDE TIMELINE (NOON → NOON)")
                .font(.caption2.monospaced().weight(.bold))
                .foregroundStyle(theme.secondaryText)

            Canvas { ctx, size in
                let samples = report.timeline
                guard samples.count > 1 else { return }
                let stepX = size.width / CGFloat(samples.count - 1)

                // Background darkness shading bars
                for (i, sample) in samples.enumerated() {
                    let x = CGFloat(i) * stepX
                    let barColor: Color
                    if sample.sunAltitude >= 0 {
                        barColor = Color.blue.opacity(0.18)
                    } else if sample.sunAltitude >= -6 {
                        barColor = Color.orange.opacity(0.28)
                    } else if sample.sunAltitude >= -18 {
                        barColor = Color.indigo.opacity(0.32)
                    } else {
                        barColor = Color.black.opacity(0.9)
                    }
                    ctx.fill(
                        Path(CGRect(x: x, y: 0, width: stepX + 1, height: size.height)),
                        with: .color(theme.isRedNightMode ? Color(red: 0.35, green: 0.04, blue: 0.04).opacity(1.0 - sample.darknessScore * 0.85) : barColor)
                    )
                }

                // Horizon line (0° altitude)
                let horizonY = size.height * 0.65
                var hPath = Path()
                hPath.move(to: CGPoint(x: 0, y: horizonY))
                hPath.addLine(to: CGPoint(x: size.width, y: horizonY))
                ctx.stroke(hPath, with: .color(theme.primaryText.opacity(0.25)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))

                // Moon altitude curve
                var moonPath = Path()
                for (i, s) in samples.enumerated() {
                    let x = CGFloat(i) * stepX
                    let y = horizonY - CGFloat(s.moonAltitude / 90.0) * horizonY
                    if i == 0 { moonPath.move(to: CGPoint(x: x, y: y)) }
                    else { moonPath.addLine(to: CGPoint(x: x, y: y)) }
                }
                ctx.stroke(moonPath, with: .color(theme.isRedNightMode ? theme.primaryText : .cyan), lineWidth: 1.8)

                // Galactic Core altitude curve
                var corePath = Path()
                for (i, s) in samples.enumerated() {
                    let x = CGFloat(i) * stepX
                    let y = horizonY - CGFloat(s.galacticCoreAltitude / 90.0) * horizonY
                    if i == 0 { corePath.move(to: CGPoint(x: x, y: y)) }
                    else { corePath.addLine(to: CGPoint(x: x, y: y)) }
                }
                ctx.stroke(corePath, with: .color(theme.accent), style: StrokeStyle(lineWidth: 2.0, dash: [5, 3]))
            }
            .frame(height: 118)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            HStack(spacing: 14) {
                legendDot(color: theme.isRedNightMode ? theme.primaryText : .cyan, label: "Moon Alt")
                legendDot(color: theme.accent, label: "Milky Way Core Alt")
                Spacer()
                Text("12p · 6p · 12a · 6a · 12p")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(theme.secondaryText)
            }
        }
        .padding(14)
        .background(theme.hudBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(theme.hudBorder, lineWidth: 1))
    }

    private func sunEventsCard(_ report: TonightSkyReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("SUN & TWILIGHT", systemImage: "sun.horizon.fill")
                .font(.caption.monospaced().weight(.bold))
                .foregroundStyle(theme.accent)

            eventRow("Golden Hour (Evening)", report.solarEvents.goldenHourEveningStart)
            eventRow("Sunset", report.solarEvents.sunset)
            eventRow("Blue Hour Ends", report.solarEvents.blueHourEveningEnd)
            eventRow("Astronomical Darkness Starts", report.solarEvents.astronomicalDusk)
            eventRow("Astronomical Darkness Ends", report.solarEvents.astronomicalDawn)
            eventRow("Blue Hour Starts (Morning)", report.solarEvents.blueHourMorningStart)
            eventRow("Sunrise", report.solarEvents.sunrise)
            eventRow("Golden Hour Ends (Morning)", report.solarEvents.goldenHourMorningEnd)
        }
        .padding(14)
        .background(theme.hudBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(theme.hudBorder, lineWidth: 1))
    }

    private func moonCard(_ report: TonightSkyReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("MOON", systemImage: report.moonPhase.symbolName)
                    .font(.caption.monospaced().weight(.bold))
                    .foregroundStyle(theme.accent)
                Spacer()
                Text(String(format: "ALT %+.1f° · AZ %.0f° %@", report.moonNow.altitudeDegrees, report.moonNow.azimuthDegrees, report.moonNow.compassDirection))
                    .font(.caption2.monospaced())
                    .foregroundStyle(theme.secondaryText)
            }

            eventRow("Moonrise", report.moonEvents.rise)
            eventRow("Peak Transit (\(String(format: "%+.0f°", report.moonEvents.transitMaxAltitude)))", report.moonEvents.transit)
            eventRow("Moonset", report.moonEvents.set)
        }
        .padding(14)
        .background(theme.hudBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(theme.hudBorder, lineWidth: 1))
    }

    private func galacticCoreCard(_ report: TonightSkyReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("MILKY WAY CORE (SGR A*)", systemImage: "aqi.medium")
                    .font(.caption.monospaced().weight(.bold))
                    .foregroundStyle(theme.accent)
                Spacer()
                Text(String(format: "ALT %+.1f° · AZ %.0f° %@", report.galacticCoreNow.altitudeDegrees, report.galacticCoreNow.azimuthDegrees, report.galacticCoreNow.compassDirection))
                    .font(.caption2.monospaced())
                    .foregroundStyle(theme.secondaryText)
            }

            eventRow("Core Rise", report.galacticCoreEvents.rise)
            eventRow("Core Transit (Peak \(String(format: "%+.0f°", report.galacticCoreEvents.transitMaxAltitude)))", report.galacticCoreEvents.transit)
            eventRow("Core Set", report.galacticCoreEvents.set)
        }
        .padding(14)
        .background(theme.hudBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(theme.hudBorder, lineWidth: 1))
    }

    private func eventRow(_ label: String, _ date: Date?) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(theme.primaryText.opacity(0.9))
            Spacer()
            Text(date.map(formatTime) ?? "—")
                .font(.caption.monospaced().weight(.bold))
                .foregroundStyle(date != nil ? theme.primaryText : theme.secondaryText)
        }
    }

    private func legendDot(color: Color, label: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label)
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundStyle(theme.secondaryText)
        }
    }

    private func labelForOffset(_ offset: Int) -> String {
        switch offset {
        case 0: "Tonight"
        case 1: "Tomorrow"
        default: "+\(offset)d"
        }
    }

    private func formatTime(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}
