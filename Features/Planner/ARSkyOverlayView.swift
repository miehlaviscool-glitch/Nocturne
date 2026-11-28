import SwiftUI

struct ProjectedSkyPoint: Sendable, Equatable {
    let point: CGPoint
    let isOnScreen: Bool
    let deltaAzimuthDeg: Double
    let deltaAltitudeDeg: Double
}

/// Pure-Swift tangent-plane celestial sky projector mapping (Azimuth, Altitude)
/// into viewfinder pixel space using compass heading, pitch altitude, and lens FOV.
enum ARSkyProjector: Sendable {
    static func signedAngularDeltaDegrees(target: Double, reference: Double) -> Double {
        var delta = (target - reference).truncatingRemainder(dividingBy: 360.0)
        if delta > 180.0 { delta -= 360.0 }
        if delta < -180.0 { delta += 360.0 }
        return delta
    }

    static func horizontalFOVDegrees(for lensKind: CameraDeviceKind?) -> Double {
        switch lensKind {
        case .ultraWide: 98.0
        case .telephoto: 28.0
        case .wide, .virtualMultiCam, .none: 64.0
        }
    }

    static func project(
        targetAzimuthDeg: Double,
        targetAltitudeDeg: Double,
        cameraAzimuthDeg: Double,
        cameraAltitudeDeg: Double,
        fovHorizontalDeg: Double,
        viewportSize: CGSize
    ) -> ProjectedSkyPoint {
        guard viewportSize.width > 1, viewportSize.height > 1 else {
            return ProjectedSkyPoint(point: .zero, isOnScreen: false, deltaAzimuthDeg: 0, deltaAltitudeDeg: 0)
        }

        let dAz = signedAngularDeltaDegrees(target: targetAzimuthDeg, reference: cameraAzimuthDeg)
        let dAlt = targetAltitudeDeg - cameraAltitudeDeg
        let aspect = Double(viewportSize.height / viewportSize.width)
        let fovVerticalDeg = max(15.0, fovHorizontalDeg * aspect)

        // Account for azimuth compression at higher camera pitch altitudes
        let cosAlt = max(0.25, cos(cameraAltitudeDeg * .pi / 180.0))
        let xNorm = 0.5 + (dAz * cosAlt) / max(10.0, fovHorizontalDeg)
        let yNorm = 0.5 - dAlt / max(10.0, fovVerticalDeg)

        let px = CGFloat(xNorm) * viewportSize.width
        let py = CGFloat(yNorm) * viewportSize.height
        let onScreen = (xNorm >= -0.05 && xNorm <= 1.05 && yNorm >= -0.05 && yNorm <= 1.05)

        return ProjectedSkyPoint(
            point: CGPoint(x: px, y: py),
            isOnScreen: onScreen,
            deltaAzimuthDeg: dAz,
            deltaAltitudeDeg: dAlt
        )
    }
}

/// Live AR Sky Overlay drawing Sun, Moon, Milky Way Galactic Core, their sky paths,
/// and compass horizon markers directly on top of the live camera viewfinder.
struct ARSkyOverlayView: View {
    let latitude: Double
    let longitude: Double
    let headingDegrees: Double
    let cameraAltitudeDegrees: Double
    let lensKind: CameraDeviceKind?
    let theme: NocturneTheme

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15.0)) { context in
            let now = context.date
            let sun = SkyEphemeris.sunPosition(date: now, latitude: latitude, longitude: longitude)
            let moon = SkyEphemeris.moonPosition(date: now, latitude: latitude, longitude: longitude)
            let moonPhase = SkyEphemeris.moonPhase(date: now)
            let core = SkyEphemeris.galacticCorePosition(date: now, latitude: latitude, longitude: longitude)

            let sunPath = SkyEphemeris.skyPath(for: .sun, around: now, latitude: latitude, longitude: longitude)
            let moonPath = SkyEphemeris.skyPath(for: .moon, around: now, latitude: latitude, longitude: longitude)
            let corePath = SkyEphemeris.skyPath(for: .galacticCore, around: now, latitude: latitude, longitude: longitude)

            let fov = ARSkyProjector.horizontalFOVDegrees(for: lensKind)

            GeometryReader { geo in
                ZStack {
                    // Sky path arcs + horizon compass line
                    Canvas { canvasCtx, size in
                        drawHorizonCompass(canvasCtx: canvasCtx, size: size, fov: fov)
                        drawPath(sunPath, color: theme.isRedNightMode ? theme.accent.opacity(0.45) : Color.yellow.opacity(0.45), dashed: false, canvasCtx: canvasCtx, size: size, fov: fov)
                        drawPath(moonPath, color: theme.isRedNightMode ? theme.primaryText.opacity(0.45) : Color.cyan.opacity(0.45), dashed: false, canvasCtx: canvasCtx, size: size, fov: fov)
                        drawPath(corePath, color: theme.isRedNightMode ? theme.accent.opacity(0.65) : Color.purple.opacity(0.65), dashed: true, canvasCtx: canvasCtx, size: size, fov: fov)
                    }

                    // Sun marker
                    bodyMarker(
                        title: "SUN",
                        subtitle: String(format: "%+.0f°", sun.altitudeDegrees),
                        symbol: "sun.max.fill",
                        color: theme.isRedNightMode ? theme.accent : .yellow,
                        coord: sun,
                        fov: fov,
                        size: geo.size
                    )

                    // Moon marker
                    bodyMarker(
                        title: "MOON \(moonPhase.illuminationPercent)%",
                        subtitle: String(format: "%+.0f° %@", moon.altitudeDegrees, moon.compassDirection),
                        symbol: moonPhase.symbolName,
                        color: theme.isRedNightMode ? theme.primaryText : .cyan,
                        coord: moon,
                        fov: fov,
                        size: geo.size
                    )

                    // Milky Way Core marker
                    bodyMarker(
                        title: "MILKY WAY CORE",
                        subtitle: String(format: "%+.0f° %@", core.altitudeDegrees, core.compassDirection),
                        symbol: "sparkles",
                        color: theme.isRedNightMode ? theme.accent : Color(red: 0.78, green: 0.56, blue: 1.0),
                        coord: core,
                        fov: fov,
                        size: geo.size
                    )

                    // Off-screen directional hint for Galactic Core & Moon
                    VStack {
                        Spacer()
                        offScreenGuidancePill(core: core, moon: moon, moonPhase: moonPhase, fov: fov, size: geo.size)
                            .padding(.bottom, 165)
                    }
                }
            }
            .allowsHitTesting(false)
        }
    }

    private func drawHorizonCompass(canvasCtx: GraphicsContext, size: CGSize, fov: Double) {
        let cardinals: [(String, Double)] = [
            ("N", 0), ("NE", 45), ("E", 90), ("SE", 135),
            ("S", 180), ("SW", 225), ("W", 270), ("NW", 315)
        ]

        var horizonPath = Path()
        var started = false
        for deg in stride(from: -60.0, through: 60.0, by: 4.0) {
            let az = JulianDate.normalizeDegrees(headingDegrees + deg)
            let proj = ARSkyProjector.project(
                targetAzimuthDeg: az,
                targetAltitudeDeg: 0,
                cameraAzimuthDeg: headingDegrees,
                cameraAltitudeDeg: cameraAltitudeDegrees,
                fovHorizontalDeg: fov,
                viewportSize: size
            )
            if !started {
                horizonPath.move(to: proj.point)
                started = true
            } else {
                horizonPath.addLine(to: proj.point)
            }
        }
        canvasCtx.stroke(
            horizonPath,
            with: .color(theme.primaryText.opacity(0.28)),
            style: StrokeStyle(lineWidth: 1, dash: [4, 4])
        )

        for (label, az) in cardinals {
            let proj = ARSkyProjector.project(
                targetAzimuthDeg: az,
                targetAltitudeDeg: 0,
                cameraAzimuthDeg: headingDegrees,
                cameraAltitudeDeg: cameraAltitudeDegrees,
                fovHorizontalDeg: fov,
                viewportSize: size
            )
            if proj.isOnScreen {
                let text = Text(label)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(theme.accent)
                canvasCtx.draw(text, at: CGPoint(x: proj.point.x, y: proj.point.y + 12))
            }
        }
    }

    private func drawPath(
        _ points: [SkyArcPoint],
        color: Color,
        dashed: Bool,
        canvasCtx: GraphicsContext,
        size: CGSize,
        fov: Double
    ) {
        var path = Path()
        var penDown = false
        var lastPoint: CGPoint?

        for arcPt in points {
            let proj = ARSkyProjector.project(
                targetAzimuthDeg: arcPt.coordinate.azimuthDegrees,
                targetAltitudeDeg: arcPt.coordinate.altitudeDegrees,
                cameraAzimuthDeg: headingDegrees,
                cameraAltitudeDeg: cameraAltitudeDegrees,
                fovHorizontalDeg: fov,
                viewportSize: size
            )
            let nearFrame = abs(proj.deltaAzimuthDeg) < 95
            if nearFrame {
                if let prev = lastPoint, hypot(proj.point.x - prev.x, proj.point.y - prev.y) < size.width * 0.6, penDown {
                    path.addLine(to: proj.point)
                } else {
                    path.move(to: proj.point)
                    penDown = true
                }
                lastPoint = proj.point
            } else {
                penDown = false
                lastPoint = nil
            }
        }

        let style = dashed ? StrokeStyle(lineWidth: 1.4, dash: [6, 5]) : StrokeStyle(lineWidth: 1.2)
        canvasCtx.stroke(path, with: .color(color), style: style)
    }

    @ViewBuilder
    private func bodyMarker(
        title: String,
        subtitle: String,
        symbol: String,
        color: Color,
        coord: HorizontalCoordinate,
        fov: Double,
        size: CGSize
    ) -> some View {
        let proj = ARSkyProjector.project(
            targetAzimuthDeg: coord.azimuthDegrees,
            targetAltitudeDeg: coord.altitudeDegrees,
            cameraAzimuthDeg: headingDegrees,
            cameraAltitudeDeg: cameraAltitudeDegrees,
            fovHorizontalDeg: fov,
            viewportSize: size
        )
        if proj.isOnScreen {
            VStack(spacing: 3) {
                ZStack {
                    Circle()
                        .strokeBorder(color, lineWidth: 1.5)
                        .frame(width: 30, height: 30)
                    Image(systemName: symbol)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(color)
                }
                VStack(spacing: 0) {
                    Text(title)
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                        .foregroundStyle(color)
                    Text(subtitle)
                        .font(.system(size: 8, weight: .medium, design: .monospaced))
                        .foregroundStyle(theme.primaryText.opacity(0.85))
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(theme.hudBackground, in: Capsule())
            }
            .opacity(coord.altitudeDegrees < 0 ? 0.45 : 1.0)
            .position(proj.point)
        }
    }

    @ViewBuilder
    private func offScreenGuidancePill(
        core: HorizontalCoordinate,
        moon: HorizontalCoordinate,
        moonPhase: MoonPhaseInfo,
        fov: Double,
        size: CGSize
    ) -> some View {
        let coreProj = ARSkyProjector.project(
            targetAzimuthDeg: core.azimuthDegrees,
            targetAltitudeDeg: core.altitudeDegrees,
            cameraAzimuthDeg: headingDegrees,
            cameraAltitudeDeg: cameraAltitudeDegrees,
            fovHorizontalDeg: fov,
            viewportSize: size
        )
        let moonProj = ARSkyProjector.project(
            targetAzimuthDeg: moon.azimuthDegrees,
            targetAltitudeDeg: moon.altitudeDegrees,
            cameraAzimuthDeg: headingDegrees,
            cameraAltitudeDeg: cameraAltitudeDegrees,
            fovHorizontalDeg: fov,
            viewportSize: size
        )

        HStack(spacing: 10) {
            Text(String(format: "HDG %.0f° · ALT %+.0f°", headingDegrees, cameraAltitudeDegrees))
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(theme.secondaryText)

            if !coreProj.isOnScreen {
                let dir = coreProj.deltaAzimuthDeg >= 0 ? "→" : "←"
                Text("\(dir) CORE \(Int(abs(coreProj.deltaAzimuthDeg).rounded()))° (\(core.compassDirection))")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(theme.accent)
            } else if !moonProj.isOnScreen {
                let dir = moonProj.deltaAzimuthDeg >= 0 ? "→" : "←"
                Text("\(dir) MOON \(moonPhase.illuminationPercent)% \(Int(abs(moonProj.deltaAzimuthDeg).rounded()))°")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(theme.primaryText)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(theme.hudBackground, in: Capsule())
    }
}
