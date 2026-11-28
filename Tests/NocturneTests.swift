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
        // Meeus Chapter 7: 1957-10-04 19:26:24 UTC (Sputnik 1 launch) -> JD 2436116.31
        let sputnik = JulianDate.from(year: 1957, month: 10, day: 4, hour: 19, minute: 26, second: 24)
        XCTAssertEqual(sputnik, 2_436_116.31, accuracy: 1e-4)

        // Meeus Example 12.a: 1987-04-10 00:00:00 UT -> JD 2446895.5, GMST = 197.693195 deg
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
        // Nine exposures of a dark sky pixel (~100) with one bright satellite crossing (950)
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
}
