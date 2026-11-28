import Foundation
import XCTest
@testable import Nocturne

final class NocturneTests: XCTestCase {
    // MARK: - Astronomy / Julian Date

    func testJulianDateAtJ2000Epoch() {
        let jd = JulianDate.from(year: 2000, month: 1, day: 1, hour: 12, minute: 0, second: 0)
        XCTAssertEqual(jd, JulianDate.j2000, accuracy: 1e-9)
        XCTAssertEqual(JulianDate.julianCenturiesSinceJ2000(jd), 0.0, accuracy: 1e-12)
    }

    func testJulianDateMatchesMeeusReferenceEpochs() {
        let sputnik = JulianDate.from(year: 1957, month: 10, day: 4, hour: 19, minute: 26, second: 24)
        XCTAssertEqual(sputnik, 2_436_116.31, accuracy: 1e-4)

        let meeusDate = JulianDate.from(year: 1987, month: 4, day: 10, hour: 0, minute: 0, second: 0)
        XCTAssertEqual(meeusDate, 2_446_895.5, accuracy: 1e-9)

        let gmst = JulianDate.greenwichMeanSiderealTimeDegrees(julianDate: meeusDate)
        XCTAssertEqual(gmst, 197.693195, accuracy: 1e-4)
    }

    func testJulianDateFromFoundationDate() {
        let epoch = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(JulianDate.from(date: epoch), JulianDate.unixEpoch, accuracy: 1e-9)

        let lstEast = JulianDate.localSiderealTimeDegrees(julianDate: JulianDate.j2000, longitudeDegrees: 15.0)
        let gmst = JulianDate.greenwichMeanSiderealTimeDegrees(julianDate: JulianDate.j2000)
        XCTAssertEqual(lstEast, JulianDate.normalizeDegrees(gmst + 15.0), accuracy: 1e-9)
    }

    // MARK: - Stacking Math

    func testStackingMeanMedianAndMax() {
        XCTAssertEqual(StackingMath.mean([]), 0)
        XCTAssertEqual(StackingMath.median([]), 0)
        XCTAssertEqual(StackingMath.maximum([]), 0)

        XCTAssertEqual(StackingMath.mean([10, 20, 30]), 20.0, accuracy: 1e-9)
        XCTAssertEqual(StackingMath.median([30, 10, 20]), 20.0, accuracy: 1e-9)
        XCTAssertEqual(StackingMath.median([40, 10, 30, 20]), 25.0, accuracy: 1e-9)
        XCTAssertEqual(StackingMath.maximum([12, 88, 45, 22]), 88.0, accuracy: 1e-9)
    }

    func testSigmaClippedMeanRejectsSatelliteTrailOutlier() {
        let samples: [Double] = [100, 102, 99, 101, 100, 98, 101, 100, 950]
        let unclipped = StackingMath.mean(samples)
        let clipped = StackingMath.sigmaClippedMean(samples, sigma: 2.5, iterations: 2)

        XCTAssertGreaterThan(unclipped, 190.0)
        XCTAssertEqual(clipped, 100.125, accuracy: 0.01)
    }

    func testSigmaClippedMeanHandlesConstantValues() {
        let constant = Array(repeating: 42.5, count: 12)
        XCTAssertEqual(StackingMath.sigmaClippedMean(constant), 42.5, accuracy: 1e-9)
    }

    // MARK: - Preset Codable Model

    func testCapturePresetCodableRoundTrip() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        let encodedAstro = try encoder.encode(CapturePreset.starsBaseline)
        let decodedAstro = try decoder.decode(CapturePreset.self, from: encodedAstro)
        XCTAssertEqual(decodedAstro, CapturePreset.starsBaseline)

        var custom = CapturePreset.standardPro
        custom.name = "Custom Ridge"
        custom.focus = .manual(0.92)
        custom.isBuiltIn = false

        let encodedCustom = try encoder.encode(custom)
        let decodedCustom = try decoder.decode(CapturePreset.self, from: encodedCustom)
        XCTAssertEqual(decodedCustom, custom)
        XCTAssertEqual(decodedCustom.focus, .manual(0.92))
    }

    // MARK: - Thermal Policy

    func testThermalPolicyThrottling() {
        XCTAssertEqual(ThermalPolicy.recommendedFrameCount(requested: 60, thermalLevel: .nominal), 60)
        XCTAssertEqual(ThermalPolicy.recommendedFrameCount(requested: 60, thermalLevel: .fair), 51)
        XCTAssertEqual(ThermalPolicy.recommendedFrameCount(requested: 60, thermalLevel: .serious), 15)
        XCTAssertEqual(ThermalPolicy.recommendedFrameCount(requested: 60, thermalLevel: .critical), 3)

        XCTAssertNil(ThermalPolicy.warningMessage(for: .nominal))
        XCTAssertNil(ThermalPolicy.warningMessage(for: .fair))
        XCTAssertNotNil(ThermalPolicy.warningMessage(for: .serious))
        XCTAssertNotNil(ThermalPolicy.warningMessage(for: .critical))
    }

    // MARK: - Milestone 2: Manual Controls, WB Gains & Lens Formats

    func testWhiteBalanceGainsClamping() {
        let clamped = WhiteBalanceMath.clampedGains(red: 0.2, green: 5.5, blue: .nan, maxGain: 4.0)
        XCTAssertEqual(clamped.red, 1.0, accuracy: 1e-6)
        XCTAssertEqual(clamped.green, 4.0, accuracy: 1e-6)
        XCTAssertEqual(clamped.blue, 1.0, accuracy: 1e-6)

        XCTAssertEqual(WhiteBalanceMath.clampKelvin(1200), WhiteBalanceMath.minKelvin)
        XCTAssertEqual(WhiteBalanceMath.clampKelvin(15000), WhiteBalanceMath.maxKelvin)
        XCTAssertEqual(WhiteBalanceMath.clampTint(-500), WhiteBalanceMath.minTint)
        XCTAssertEqual(WhiteBalanceMath.clampTint(300), WhiteBalanceMath.maxTint)
    }

    func testExposureFormattingAndLogScaleRoundTrip() {
        XCTAssertEqual(ExposureFormatter.formatShutter(1.0 / 1000.0), "1/1000s")
        XCTAssertEqual(ExposureFormatter.formatShutter(0.5), "0.5s")
        XCTAssertEqual(ExposureFormatter.formatShutter(1.0), "1.0s")
        XCTAssertEqual(ExposureFormatter.formatISO(1600.4), "1600")
        XCTAssertEqual(ExposureFormatter.formatFocus(1.0, isInfinityLocked: true), "∞")
        XCTAssertEqual(ExposureFormatter.formatFocus(0.42, isInfinityLocked: false), "0.42")
        XCTAssertEqual(ExposureFormatter.formatKelvin(4020), "4000K")
        XCTAssertEqual(ExposureFormatter.formatEV(0.01), "0.0 EV")
        XCTAssertEqual(ExposureFormatter.formatEV(-1.5), "-1.5 EV")

        let recovered = ExposureFormatter.logValue(
            normalized: ExposureFormatter.normalizedLog(value: 800, min: 32, max: 6400),
            min: 32,
            max: 6400
        )
        XCTAssertEqual(recovered, 800, accuracy: 1e-6)
    }

    func testManualControlsRequirePhysicalLensPolicy() {
        var state = ManualControlState()
        XCTAssertFalse(state.requiresPhysicalLens)

        state.focusMode = .infinityLock
        XCTAssertTrue(state.requiresPhysicalLens)

        state.focusMode = .auto
        state.isoMode = .manual
        XCTAssertTrue(state.requiresPhysicalLens)
    }

    func testLensDescriptorFormatsAndMegapixels() {
        let proWide = CameraLensDescriptor(
            id: "wide-48mp",
            localizedName: "Back Wide Camera",
            shortLabel: "1×",
            deviceKind: .wide,
            isVirtual: false,
            minISO: 34,
            maxISO: 3072,
            minExposureSeconds: 1.0 / 8000.0,
            maxExposureSeconds: 1.0,
            minExposureBias: -8,
            maxExposureBias: 8,
            maxWhiteBalanceGain: 4.0,
            maxPhotoWidth: 8064,
            maxPhotoHeight: 6048,
            supportsBayerRAW: true,
            supportsProRAW: true
        )
        XCTAssertEqual(proWide.maxPhotoMegapixels, 49)
        XCTAssertEqual(proWide.availableFormats, [.heif, .jpeg, .bayerRAW, .appleProRAW, .rawPlusHEIF])
    }

    // MARK: - Milestone 3: Histogram, Horizon Level & Tripod Stability

    func testHistogramDownsamplingAndClippingWarnings() {
        var r = [UInt](repeating: 0, count: 256)
        var g = [UInt](repeating: 0, count: 256)
        var b = [UInt](repeating: 0, count: 256)

        // 500 mid-tone pixels, 300 shadow-clipped pixels, 200 highlight-clipped pixels (total 1000)
        r[120] = 500; g[120] = 500; b[120] = 500
        r[1] = 300; g[1] = 300; b[1] = 300
        r[254] = 200; g[254] = 200; b[254] = 200

        let snap = HistogramMath.buildSnapshot(red256: r, green256: g, blue256: b, targetBins: 64)
        XCTAssertEqual(snap.red.count, 64)
        XCTAssertEqual(snap.luma.count, 64)
        XCTAssertEqual(snap.highlightClipPercent, 20.0, accuracy: 0.5)
        XCTAssertEqual(snap.shadowClipPercent, 30.0, accuracy: 0.5)
        XCTAssertTrue(snap.hasHighlightClipping)
        XCTAssertTrue(snap.hasShadowClipping)
    }

    func testHorizonMathRollAndZenithAltitude() {
        // Perfectly upright portrait: gravity = (0, -1, 0)
        let uprightRoll = HorizonMath.rollDegrees(gravityX: 0, gravityY: -1, gravityZ: 0, interfaceRotationAngle: 90)
        XCTAssertEqual(uprightRoll, 0.0, accuracy: 1e-6)
        XCTAssertEqual(HorizonMath.cameraAltitudeDegrees(gravityZ: 0), 0.0, accuracy: 1e-6)

        // Tilted 30 degrees in portrait
        let rad = 30.0 * .pi / 180.0
        let tiltedRoll = HorizonMath.rollDegrees(gravityX: sin(rad), gravityY: -cos(rad), gravityZ: 0, interfaceRotationAngle: 90)
        XCTAssertEqual(tiltedRoll, 30.0, accuracy: 1e-4)

        // Pointing straight at zenith: gravity = (0, 0, 1)
        let zenithRoll = HorizonMath.rollDegrees(gravityX: 0, gravityY: 0, gravityZ: 1, interfaceRotationAngle: 90)
        XCTAssertEqual(zenithRoll, 0.0, accuracy: 1e-6)
        XCTAssertEqual(HorizonMath.cameraAltitudeDegrees(gravityZ: 1.0), 90.0, accuracy: 1e-6)
    }

    func testTripodStabilityAnalyzerTransitions() {
        var analyzer = TripodStabilityAnalyzer(
            windowSeconds: 1.0,
            requiredStillSeconds: 1.5,
            maxStillRotationRadPerSec: 0.02,
            maxStillAccelG: 0.02
        )

        var state: TripodStabilityState = .handheld
        // Feed handheld shaky motion
        for i in 0..<10 {
            let sample = MotionSample(
                timestamp: Double(i) * 0.1,
                gravityX: 0, gravityY: -1, gravityZ: 0,
                pitchRadians: 0, rollRadians: 0, yawRadians: 0,
                rotationRateMagnitude: 0.25,
                userAccelerationMagnitude: 0.15
            )
            state = analyzer.ingest(sample)
        }
        XCTAssertEqual(state, .handheld)

        // Feed still tripod motion for 0.8s -> stabilizing
        for i in 10..<28 {
            let sample = MotionSample(
                timestamp: Double(i) * 0.1,
                gravityX: 0, gravityY: -1, gravityZ: 0,
                pitchRadians: 0, rollRadians: 0, yawRadians: 0,
                rotationRateMagnitude: 0.002,
                userAccelerationMagnitude: 0.002
            )
            state = analyzer.ingest(sample)
        }
        XCTAssertEqual(state, .stabilizing)

        // Continue still motion past requiredStillSeconds -> tripodLocked
        for i in 28..<45 {
            let sample = MotionSample(
                timestamp: Double(i) * 0.1,
                gravityX: 0, gravityY: -1, gravityZ: 0,
                pitchRadians: 0, rollRadians: 0, yawRadians: 0,
                rotationRateMagnitude: 0.001,
                userAccelerationMagnitude: 0.001
            )
            state = analyzer.ingest(sample)
        }
        XCTAssertEqual(state, .tripodLocked)

        // Sudden bump drops back to handheld
        let bump = MotionSample(
            timestamp: 4.6,
            gravityX: 0, gravityY: -1, gravityZ: 0,
            pitchRadians: 0, rollRadians: 0, yawRadians: 0,
            rotationRateMagnitude: 0.4,
            userAccelerationMagnitude: 0.2
        )
        XCTAssertEqual(analyzer.ingest(bump), .handheld)
    }

    // MARK: - Milestone 4: Star Centroid Alignment, Lucky Imaging & Streaming Stack Math

    func testStarCentroidDetectionAndRigidAlignment() {
        let width = 128
        let height = 128
        let starsTrue: [(Double, Double)] = [
            (25, 30), (88, 24), (42, 76), (96, 82), (64, 52), (30, 102)
        ]

        func renderStarfield(_ coords: [(Double, Double)]) -> [Float] {
            var img = [Float](repeating: 0.02, count: width * height)
            for (sx, sy) in coords {
                for y in max(0, Int(sy) - 3)...min(height - 1, Int(sy) + 3) {
                    for x in max(0, Int(sx) - 3)...min(width - 1, Int(sx) + 3) {
                        let d2 = (Double(x) - sx) * (Double(x) - sx) + (Double(y) - sy) * (Double(y) - sy)
                        img[y * width + x] += Float(0.9 * exp(-d2 / 1.4))
                    }
                }
            }
            return img
        }

        // Shift moving frame by (-7.5, +5.25) so alignment must recover (+7.5, -5.25)
        let refImg = renderStarfield(starsTrue)
        let movImg = renderStarfield(starsTrue.map { ($0.0 - 7.5, $0.1 + 5.25) })

        let refStars = StarCentroidMatcher.detectStars(luma: refImg, width: width, height: height)
        let movStars = StarCentroidMatcher.detectStars(luma: movImg, width: width, height: height)
        XCTAssertGreaterThanOrEqual(refStars.count, 5)
        XCTAssertGreaterThanOrEqual(movStars.count, 5)

        let transform = StarCentroidMatcher.estimateTransform(
            reference: refStars,
            moving: movStars,
            center: CGPoint(x: Double(width) * 0.5, y: Double(height) * 0.5)
        )
        XCTAssertGreaterThanOrEqual(transform.inlierCount, 5)
        XCTAssertEqual(transform.dx, 7.5, accuracy: 0.35)
        XCTAssertEqual(transform.dy, -5.25, accuracy: 0.35)
        XCTAssertEqual(transform.rotationRadians, 0.0, accuracy: 0.02)
    }

    func testLuckyImagingLaplacianSharpnessScoring() {
        let w = 64
        let h = 64
        var sharp = [Float](repeating: 0.0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                sharp[y * w + x] = ((x / 4 + y / 4) % 2 == 0) ? 1.0 : 0.0
            }
        }

        // 3x3 box-blurred version of the same scene
        var blurred = [Float](repeating: 0.0, count: w * h)
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) {
                var s: Float = 0
                for dy in -1...1 {
                    for dx in -1...1 {
                        s += sharp[(y + dy) * w + (x + dx)]
                    }
                }
                blurred[y * w + x] = s / 9.0
            }
        }

        let sharpScore = SharpnessScorer.laplacianVariance(luma: sharp, width: w, height: h)
        let blurScore = SharpnessScorer.laplacianVariance(luma: blurred, width: w, height: h)
        XCTAssertGreaterThan(sharpScore, blurScore * 5.0)
    }

    func testStreamingWelfordSigmaClipAndCometDecay() {
        let samples: [Double] = [0.20, 0.21, 0.19, 0.20, 0.21, 0.95, 0.20, 0.19, 0.20]
        let streaming = StackingMath.streamingWelfordSigmaClippedMean(samples, sigmaThreshold: 2.5)
        XCTAssertEqual(streaming, 0.20, accuracy: 0.01)

        // Bright star passed on frame 0 (0.9) and then dark sky (0.05) for 3 frames -> decays smoothly
        let comet = StackingMath.cometTrailAccumulate([0.9, 0.05, 0.05, 0.05], decay: 0.9)
        XCTAssertEqual(comet, 0.9 * 0.9 * 0.9 * 0.9, accuracy: 1e-6)
    }

    // MARK: - Milestone 5: All 16 Sky/Astro Presets, Custom Persistence & Transient Detectors

    func testAll16BuiltInSkyAstroPresetsExistAndRoundTripJSON() throws {
        let requiredIDs: Set<String> = [
            "moon", "stars-astro", "milky-way", "star-trails",
            "sky-clouds", "golden-hour", "blue-hour", "night-city",
            "aurora", "lightning", "fireworks", "light-trails",
            "silky-water", "meteor-shower", "eclipse", "iss-satellite"
        ]
        let builtInIDs = Set(PresetCatalog.allBuiltIn.map(\.id))
        XCTAssertTrue(requiredIDs.isSubset(of: builtInIDs))

        // Verify full catalog JSON round-trip
        let data = try JSONEncoder().encode(PresetCatalog.allBuiltIn)
        let decoded = try JSONDecoder().decode([CapturePreset].self, from: data)
        XCTAssertEqual(decoded, PresetCatalog.allBuiltIn)

        // Spot-check key domain behaviors
        XCTAssertTrue(PresetCatalog.eclipse.requiresSafetyWarning)
        XCTAssertEqual(PresetCatalog.eclipse.stacking.hdrBracketEVs.count, 5)
        XCTAssertEqual(PresetCatalog.moon.lensPreference, .maxTelephoto)
        XCTAssertNotNil(PresetCatalog.moon.stacking.luckyImagingKeepFraction)
        XCTAssertEqual(PresetCatalog.starsAstro.stacking.alignment, .starCentroid)
        XCTAssertTrue(PresetCatalog.starsAstro.stacking.useDarkFrameSubtraction)
        XCTAssertTrue(PresetCatalog.starTrails.stacking.exportTimelapseVideo)
        XCTAssertEqual(PresetCatalog.lightning.specialBehavior, .lightningAutoTrigger)
        XCTAssertEqual(PresetCatalog.silkyWater.makeStackingJobConfig(ndStops: .nd64).targetFrames, 60)
    }

    @MainActor
    func testCustomPresetStorePersistence() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("nocturne-tests-\(UUID().uuidString)", isDirectory: true)
        let fileURL = tempDir.appendingPathComponent("presets.json")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = PresetStore(storageURL: fileURL)
        let custom = store.duplicateAndCustomize(from: PresetCatalog.milkyWay, newName: "Desert Core")
        XCTAssertFalse(custom.isBuiltIn)
        XCTAssertEqual(store.customPresets.count, 1)

        let reloaded = PresetStore(storageURL: fileURL)
        XCTAssertEqual(reloaded.customPresets.count, 1)
        XCTAssertEqual(reloaded.customPresets.first?.name, "Desert Core")

        reloaded.deleteCustomPreset(id: custom.id)
        XCTAssertTrue(reloaded.customPresets.isEmpty)
    }

    func testLightningAndMeteorTransientDetectors() {
        var lightning = TransientEventDetector(gridWidth: 8, gridHeight: 8)
        let darkSky = [Float](repeating: 0.04, count: 64)
        let boltSky = [Float](repeating: 0.55, count: 64)

        XCTAssertFalse(lightning.evaluateLightning(lumaGrid: darkSky).triggered)
        XCTAssertFalse(lightning.evaluateLightning(lumaGrid: darkSky).triggered)
        XCTAssertTrue(lightning.evaluateLightning(lumaGrid: boltSky).triggered)

        var meteor = TransientEventDetector(gridWidth: 8, gridHeight: 8)
        var streakSky = darkSky
        streakSky[10] = 0.85
        streakSky[19] = 0.82
        streakSky[28] = 0.78

        XCTAssertFalse(meteor.evaluateMeteorStreak(lumaGrid: darkSky).triggered)
        XCTAssertTrue(meteor.evaluateMeteorStreak(lumaGrid: streakSky).triggered)

        // Whole-frame flash should NOT trigger localized meteor detector
        XCTAssertFalse(meteor.evaluateMeteorStreak(lumaGrid: darkSky).triggered)
        XCTAssertFalse(meteor.evaluateMeteorStreak(lumaGrid: boltSky).triggered)
    }

    // MARK: - Milestone 6: Offline Solar, Lunar, Galactic Core Ephemeris & AR Sky Projection

    func testSolarEphemerisEquinoxAndSolstices() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!

        // March 20, 2026 Vernal Equinox -> solar declination near 0 deg
        let equinox = utc.date(from: DateComponents(year: 2026, month: 3, day: 20, hour: 15, minute: 0))!
        let eqSun = SkyEphemeris.sunEquatorial(julianDate: JulianDate.from(date: equinox))
        XCTAssertEqual(eqSun.declinationDegrees, 0.0, accuracy: 0.6)

        // June 21, 2026 Summer Solstice -> solar declination near +23.44 deg
        let juneSolstice = utc.date(from: DateComponents(year: 2026, month: 6, day: 21, hour: 12, minute: 0))!
        let juneSun = SkyEphemeris.sunEquatorial(julianDate: JulianDate.from(date: juneSolstice))
        XCTAssertEqual(juneSun.declinationDegrees, 23.44, accuracy: 0.35)

        // Dec 21, 2026 Winter Solstice -> solar declination near -23.44 deg
        let decSolstice = utc.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 12, minute: 0))!
        let decSun = SkyEphemeris.sunEquatorial(julianDate: JulianDate.from(date: decSolstice))
        XCTAssertEqual(decSun.declinationDegrees, -23.44, accuracy: 0.35)

        // Solar noon at Greenwich (51.48°N, 0°E) on June solstice should be high in the South (~62° alt, ~180° az)
        let noonPos = SkyEphemeris.sunPosition(date: juneSolstice, latitude: 51.48, longitude: 0.0)
        XCTAssertEqual(noonPos.altitudeDegrees, 61.96, accuracy: 1.0)
        XCTAssertEqual(noonPos.azimuthDegrees, 180.0, accuracy: 3.0)
    }

    func testLunarPhaseKnownNewAndFullMoons() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!

        // April 8, 2024 18:21 UTC — Total Solar Eclipse (exact New Moon)
        let newMoonDate = utc.date(from: DateComponents(year: 2024, month: 4, day: 8, hour: 18, minute: 21))!
        let newMoon = SkyEphemeris.moonPhase(date: newMoonDate)
        XCTAssertLessThan(newMoon.illuminationFraction, 0.02)

        // April 23, 2024 23:49 UTC — Exact Full Moon
        let fullMoonDate = utc.date(from: DateComponents(year: 2024, month: 4, day: 23, hour: 23, minute: 49))!
        let fullMoon = SkyEphemeris.moonPhase(date: fullMoonDate)
        XCTAssertGreaterThan(fullMoon.illuminationFraction, 0.98)
        XCTAssertEqual(fullMoon.phaseName, "Full Moon")
    }

    func testGalacticCoreTransitAndTonightDashboard() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!

        // Mid-July night at 35°N, 0°E: Galactic core (Dec -29°) transits due South around ~26° peak altitude
        let julyDate = utc.date(from: DateComponents(year: 2026, month: 7, day: 15, hour: 22, minute: 0))!
        let report = SkyEphemeris.tonightReport(date: julyDate, latitude: 35.0, longitude: 0.0)

        XCTAssertEqual(report.timeline.count, 97)
        XCTAssertTrue((0...100).contains(report.moonInterferenceScore))
        XCTAssertNotNil(report.solarEvents.sunset)
        XCTAssertNotNil(report.solarEvents.sunrise)
        XCTAssertEqual(report.galacticCoreEvents.transitMaxAltitude, 26.0, accuracy: 1.5)
    }

    func testARSkyProjectorNorthWrapAndCenter() {
        let size = CGSize(width: 400, height: 800)

        // Target directly centered on camera pointing vector
        let centered = ARSkyProjector.project(
            targetAzimuthDeg: 180,
            targetAltitudeDeg: 30,
            cameraAzimuthDeg: 180,
            cameraAltitudeDeg: 30,
            fovHorizontalDeg: 64,
            viewportSize: size
        )
        XCTAssertTrue(centered.isOnScreen)
        XCTAssertEqual(centered.point.x, 200, accuracy: 0.5)
        XCTAssertEqual(centered.point.y, 400, accuracy: 0.5)

        // North wrap: camera at 355°, target at 10° -> +15° to the right of center
        let wrapped = ARSkyProjector.project(
            targetAzimuthDeg: 10,
            targetAltitudeDeg: 0,
            cameraAzimuthDeg: 355,
            cameraAltitudeDeg: 0,
            fovHorizontalDeg: 60,
            viewportSize: size
        )
        XCTAssertTrue(wrapped.isOnScreen)
        XCTAssertEqual(wrapped.deltaAzimuthDeg, 15.0, accuracy: 1e-6)
        XCTAssertGreaterThan(wrapped.point.x, 200)
    }

    // MARK: - Milestone 7: Settings Persistence & In-App Session Gallery

    func testAppSettingsCodableRoundTrip() throws {
        var settings = AppSettingsData()
        settings.hasCompletedOnboarding = true
        settings.defaultFormat = .rawPlusHEIF
        settings.gridType = .goldenRatio
        settings.redNightModeEnabled = true
        settings.stackingQuality = .maximum
        settings.alwaysExport16BitTIFF = true

        let encoded = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(AppSettingsData.self, from: encoded)
        XCTAssertEqual(decoded, settings)
    }

    @MainActor
    func testSessionGalleryStorePersistenceAndDeletion() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("nocturne-gallery-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = SessionGalleryStore(baseDirectory: tempDir)
        store.recordCapture(
            presetName: "Milky Way",
            modeLabel: "Sigma-Clipped Mean",
            lensName: "Back Wide Camera",
            iso: 3200,
            shutterSeconds: 1.0,
            framesCaptured: 45,
            framesAccepted: 45,
            framesRejectedLucky: 0,
            formatLabel: "HEIF + 16-bit TIFF",
            exported16BitTIFF: true,
            exportedTimelapse: false,
            photoAssetID: "asset-1",
            thumbnail: nil
        )
        XCTAssertEqual(store.records.count, 1)
        XCTAssertTrue(store.records[0].isStacked)

        let reloaded = SessionGalleryStore(baseDirectory: tempDir)
        XCTAssertEqual(reloaded.records.count, 1)
        XCTAssertEqual(reloaded.records[0].presetName, "Milky Way")

        reloaded.delete(id: reloaded.records[0].id)
        XCTAssertTrue(reloaded.records.isEmpty)
    }
}
