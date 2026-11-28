import SwiftUI

// MARK: - Composition Grid Overlay (Rule of Thirds / Golden Ratio / Crosshair)

struct CompositionGridOverlay: View {
    let gridType: GridOverlayType
    let lineColor: Color

    var body: some View {
        if gridType != .off {
            Canvas { context, size in
                var path = Path()
                switch gridType {
                case .off:
                    break
                case .ruleOfThirds:
                    let xs = [size.width / 3.0, size.width * 2.0 / 3.0]
                    let ys = [size.height / 3.0, size.height * 2.0 / 3.0]
                    for x in xs {
                        path.move(to: CGPoint(x: x, y: 0))
                        path.addLine(to: CGPoint(x: x, y: size.height))
                    }
                    for y in ys {
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: size.width, y: y))
                    }
                case .goldenRatio:
                    // Phi proportions: 0.382 and 0.618
                    let xs = [size.width * 0.381966, size.width * 0.618034]
                    let ys = [size.height * 0.381966, size.height * 0.618034]
                    for x in xs {
                        path.move(to: CGPoint(x: x, y: 0))
                        path.addLine(to: CGPoint(x: x, y: size.height))
                    }
                    for y in ys {
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: size.width, y: y))
                    }
                case .crosshair:
                    let cx = size.width * 0.5
                    let cy = size.height * 0.5
                    path.move(to: CGPoint(x: cx - 36, y: cy))
                    path.addLine(to: CGPoint(x: cx + 36, y: cy))
                    path.move(to: CGPoint(x: cx, y: cy - 36))
                    path.addLine(to: CGPoint(x: cx, y: cy + 36))
                }
                context.stroke(path, with: .color(lineColor), lineWidth: 0.8)
            }
            .allowsHitTesting(false)
        }
    }
}

// MARK: - Live RGB / Luma Histogram Widget with Clipping Warnings

struct LiveHistogramView: View {
    let histogram: HistogramSnapshot
    let theme: NocturneTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ZStack {
                Canvas { context, size in
                    if theme.isRedNightMode {
                        drawChannel(histogram.luma, color: Color(red: 0.90, green: 0.14, blue: 0.14).opacity(0.65), in: size, context: context)
                    } else {
                        drawChannel(histogram.red, color: Color.red.opacity(0.45), in: size, context: context)
                        drawChannel(histogram.green, color: Color.green.opacity(0.42), in: size, context: context)
                        drawChannel(histogram.blue, color: Color.blue.opacity(0.48), in: size, context: context)
                        drawChannel(histogram.luma, color: Color.white.opacity(0.55), in: size, context: context, strokeOnly: true)
                    }
                }
                .frame(width: 124, height: 42)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(theme.hudBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(theme.hudBorder, lineWidth: 1)
            )

            // Clipping warning pills
            HStack(spacing: 6) {
                if histogram.hasShadowClipping {
                    Text(String(format: "SHD %.0f%%", histogram.shadowClipPercent))
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                        .foregroundStyle(theme.isRedNightMode ? theme.primaryText : .cyan)
                }
                Spacer(minLength: 0)
                if histogram.hasHighlightClipping {
                    Text(String(format: "CLIP %.0f%%", histogram.highlightClipPercent))
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                        .foregroundStyle(theme.warningTint)
                }
            }
            .frame(width: 136)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            String(
                format: "Live histogram. Highlight clipping %.0f percent, shadow clipping %.0f percent",
                histogram.highlightClipPercent,
                histogram.shadowClipPercent
            )
        )
    }

    private func drawChannel(
        _ bins: [Float],
        color: Color,
        in size: CGSize,
        context: GraphicsContext,
        strokeOnly: Bool = false
    ) {
        guard bins.count > 1 else { return }
        let stepX = size.width / CGFloat(bins.count - 1)
        var path = Path()
        if !strokeOnly {
            path.move(to: CGPoint(x: 0, y: size.height))
        }
        for (idx, value) in bins.enumerated() {
            let x = CGFloat(idx) * stepX
            let y = size.height - CGFloat(max(0, min(1, value))) * (size.height - 2)
            if idx == 0 && strokeOnly {
                path.move(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }
        if strokeOnly {
            context.stroke(path, with: .color(color), lineWidth: 1.0)
        } else {
            path.addLine(to: CGPoint(x: size.width, y: size.height))
            path.closeSubpath()
            context.fill(path, with: .color(color))
        }
    }
}

// MARK: - Digital Horizon Level Overlay

struct DigitalHorizonLevelOverlay: View {
    let monitor: MotionStabilityMonitor
    let theme: NocturneTheme

    var body: some View {
        ZStack {
            if monitor.isPointingNearZenith {
                VStack(spacing: 4) {
                    Circle()
                        .strokeBorder(theme.accent.opacity(0.65), lineWidth: 1.2)
                        .frame(width: 44, height: 44)
                    Text(String(format: "ALT %+.0f°", monitor.altitudeDegrees))
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(theme.secondaryText)
                }
            } else {
                let isLevel = monitor.isLevel
                let lineTint = isLevel ? theme.levelLockedTint : theme.primaryText.opacity(0.72)

                ZStack {
                    // Fixed reference ticks
                    HStack(spacing: 124) {
                        Rectangle().fill(theme.primaryText.opacity(0.45)).frame(width: 14, height: 1.2)
                        Rectangle().fill(theme.primaryText.opacity(0.45)).frame(width: 14, height: 1.2)
                    }

                    // Rotating horizon bar
                    Rectangle()
                        .fill(lineTint)
                        .frame(width: 112, height: isLevel ? 2.2 : 1.4)
                        .rotationEffect(.degrees(-monitor.rollDegrees))
                        .animation(.linear(duration: 0.06), value: monitor.rollDegrees)

                    Text(String(format: "%+.1f°", monitor.rollDegrees))
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(lineTint)
                        .offset(y: 16)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Punch-In Focus Loupe Magnifier

struct FocusLoupeOverlay: View {
    let loupeImage: CGImage?
    let theme: NocturneTheme
    let onDismiss: () -> Void

    var body: some View {
        ZStack {
            if let loupeImage {
                Image(decorative: loupeImage, scale: 1.0)
                    .resizable()
                    .scaledToFill()
                    .colorMultiply(theme.isRedNightMode ? Color(red: 1.0, green: 0.18, blue: 0.18) : .white)
            } else {
                Color.black
                Text("LOUPE")
                    .font(.caption2.monospaced())
                    .foregroundStyle(theme.secondaryText)
            }

            // Hairline focus crosshair
            Path { path in
                path.move(to: CGPoint(x: 68, y: 48))
                path.addLine(to: CGPoint(x: 68, y: 88))
                path.move(to: CGPoint(x: 48, y: 68))
                path.addLine(to: CGPoint(x: 88, y: 68))
            }
            .stroke(theme.accent.opacity(0.85), lineWidth: 1.0)

            VStack {
                HStack {
                    Text("4×")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(theme.accent, in: Capsule())
                    Spacer()
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(theme.primaryText)
                            .padding(5)
                            .background(.black.opacity(0.65), in: Circle())
                    }
                    .accessibilityLabel("Close focus loupe")
                }
                Spacer()
            }
            .padding(8)
        }
        .frame(width: 136, height: 136)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(theme.accent, lineWidth: 1.8)
        )
        .shadow(color: .black.opacity(0.6), radius: 8)
    }
}
