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
}
