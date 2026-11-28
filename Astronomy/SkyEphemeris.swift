import Foundation

// MARK: - Celestial Coordinate & Report Models

struct HorizontalCoordinate: Sendable, Equatable {
    /// Degrees above horizon [-90, +90].
    let altitudeDegrees: Double
    /// Degrees clockwise from True North [0, 360): 0=N, 90=E, 180=S, 270=W.
    let azimuthDegrees: Double

    var compassDirection: String {
        let dirs = ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE",
                    "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW"]
        let idx = Int(((azimuthDegrees + 11.25).truncatingRemainder(dividingBy: 360.0)) / 22.5)
        return dirs[max(0, min(dirs.count - 1, idx))]
    }
}

struct EquatorialCoordinate: Sendable, Equatable {
    /// Right Ascension in degrees [0, 360).
    let rightAscensionDegrees: Double
    /// Declination in degrees [-90, +90].
    let declinationDegrees: Double
}

struct MoonPhaseInfo: Sendable, Equatable {
    /// Phase cycle fraction [0, 1): 0=New, 0.25=First Quarter, 0.5=Full, 0.75=Last Quarter.
    let phaseFraction: Double
    /// Illuminated fraction [0, 1].
    let illuminationFraction: Double
    let phaseName: String
    let symbolName: String

    var illuminationPercent: Int {
        Int((illuminationFraction * 100.0).rounded())
    }
}

struct SolarDayEvents: Sendable, Equatable {
    let sunrise: Date?
    let sunset: Date?
    let goldenHourMorningEnd: Date?
    let goldenHourEveningStart: Date?
    let blueHourMorningStart: Date?
    let blueHourEveningEnd: Date?
    let astronomicalDawn: Date?
    let astronomicalDusk: Date?
}

struct RiseSetEvents: Sendable, Equatable {
    let rise: Date?
    let transit: Date?
    let transitMaxAltitude: Double
    let set: Date?
}

struct SkyTimelineSample: Identifiable, Sendable, Equatable {
    let id: Int
    let date: Date
    let sunAltitude: Double
    let moonAltitude: Double
    let galacticCoreAltitude: Double
    let darknessScore: Double // 0 (day) .. 1 (astronomical dark)
}

struct TonightSkyReport: Sendable, Equatable {
    let referenceDate: Date
    let latitude: Double
    let longitude: Double
    let sunNow: HorizontalCoordinate
    let moonNow: HorizontalCoordinate
    let moonPhase: MoonPhaseInfo
    let galacticCoreNow: HorizontalCoordinate
    let solarEvents: SolarDayEvents
    let moonEvents: RiseSetEvents
    let galacticCoreEvents: RiseSetEvents
    let timeline: [SkyTimelineSample]
    let bestWindowStart: Date?
    let bestWindowEnd: Date?
    /// 0 (no moon interference) to 100 (bright full moon high in dark window).
    let moonInterferenceScore: Int
    let skyConditionSummary: String
}

struct SkyArcPoint: Identifiable, Sendable, Equatable {
    let id: Int
    let date: Date
    let coordinate: HorizontalCoordinate
}

// MARK: - Offline Meeus / SunCalc Ephemeris Engine

enum SkyEphemeris: Sendable {
    private static let deg2rad = Double.pi / 180.0
    private static let rad2deg = 180.0 / Double.pi
    private static let obliquityDeg = 23.4397

    /// Sagittarius A* (Milky Way Galactic Core, J2000): RA 17h 45m 40s, Dec -29° 00' 28"
    static let galacticCoreJ2000 = EquatorialCoordinate(
        rightAscensionDegrees: 266.4168,
        declinationDegrees: -29.0078
    )

    // MARK: - Solar Position (SunCalc / Meeus)

    static func sunEquatorial(julianDate jd: Double) -> EquatorialCoordinate {
        let d = jd - JulianDate.j2000
        let mDeg = JulianDate.normalizeDegrees(357.5291 + 0.98560028 * d)
        let mRad = mDeg * deg2rad
        let centerDeg = 1.9148 * sin(mRad) + 0.0200 * sin(2 * mRad) + 0.0003 * sin(3 * mRad)
        let lambdaDeg = JulianDate.normalizeDegrees(mDeg + centerDeg + 102.9372 + 180.0)
        return eclipticToEquatorial(longitudeDeg: lambdaDeg, latitudeDeg: 0)
    }

    static func sunPosition(date: Date, latitude: Double, longitude: Double) -> HorizontalCoordinate {
        let jd = JulianDate.from(date: date)
        let eq = sunEquatorial(julianDate: jd)
        return equatorialToHorizontal(eq, latitude: latitude, longitude: longitude, julianDate: jd)
    }

    // MARK: - Lunar Position & Phase (Meeus / SunCalc)

    static func moonEquatorial(julianDate jd: Double) -> EquatorialCoordinate {
        let d = jd - JulianDate.j2000
        let lDeg = JulianDate.normalizeDegrees(218.316 + 13.176396 * d)
        let mDeg = JulianDate.normalizeDegrees(134.963 + 13.064993 * d)
        let fDeg = JulianDate.normalizeDegrees(93.272 + 13.229350 * d)

        let lonDeg = JulianDate.normalizeDegrees(lDeg + 6.289 * sin(mDeg * deg2rad))
        let latDeg = 5.128 * sin(fDeg * deg2rad)
        return eclipticToEquatorial(longitudeDeg: lonDeg, latitudeDeg: latDeg)
    }

    static func moonPosition(date: Date, latitude: Double, longitude: Double) -> HorizontalCoordinate {
        let jd = JulianDate.from(date: date)
        let eq = moonEquatorial(julianDate: jd)
        return equatorialToHorizontal(eq, latitude: latitude, longitude: longitude, julianDate: jd)
    }

    static func moonPhase(date: Date) -> MoonPhaseInfo {
        let jd = JulianDate.from(date: date)
        let sunEq = sunEquatorial(julianDate: jd)
        let moonEq = moonEquatorial(julianDate: jd)

        let sDec = sunEq.declinationDegrees * deg2rad
        let mDec = moonEq.declinationDegrees * deg2rad
        let dRA = (sunEq.rightAscensionDegrees - moonEq.rightAscensionDegrees) * deg2rad

        // Geocentric elongation angle psi between Sun and Moon
        let cosPhi = max(-1.0, min(1.0, sin(sDec) * sin(mDec) + cos(sDec) * cos(mDec) * cos(dRA)))
        let phi = acos(cosPhi)

        // Phase angle (approximate with Earth-Sun >> Earth-Moon ratio 1 / 389.2)
        let inc = atan2(389.2 * sin(phi), 1.0 - 389.2 * cos(phi))
        let illumination = max(0.0, min(1.0, (1.0 + cos(inc)) * 0.5))

        // Determine waxing vs waning via cross sign of ecliptic/equatorial longitude difference
        let angle = atan2(
            cos(sDec) * sin(dRA),
            sin(sDec) * cos(mDec) - cos(sDec) * sin(mDec) * cos(dRA)
        )
        var phase = 0.5 + 0.5 * (inc / Double.pi) * (angle < 0 ? -1.0 : 1.0)
        phase = phase.truncatingRemainder(dividingBy: 1.0)
        if phase < 0 { phase += 1.0 }

        let (name, symbol) = moonPhaseNameAndSymbol(fraction: phase)
        return MoonPhaseInfo(
            phaseFraction: phase,
            illuminationFraction: illumination,
            phaseName: name,
            symbolName: symbol
        )
    }

    // MARK: - Milky Way Galactic Core

    static func galacticCorePosition(date: Date, latitude: Double, longitude: Double) -> HorizontalCoordinate {
        let jd = JulianDate.from(date: date)
        return equatorialToHorizontal(
            galacticCoreJ2000,
            latitude: latitude,
            longitude: longitude,
            julianDate: jd
        )
    }

    // MARK: - Coordinate Transformations

    static func eclipticToEquatorial(longitudeDeg: Double, latitudeDeg: Double) -> EquatorialCoordinate {
        let lam = longitudeDeg * deg2rad
        let bet = latitudeDeg * deg2rad
        let eps = obliquityDeg * deg2rad

        let sinDec = sin(bet) * cos(eps) + cos(bet) * sin(eps) * sin(lam)
        let dec = asin(max(-1.0, min(1.0, sinDec))) * rad2deg

        let y = sin(lam) * cos(eps) - tan(bet) * sin(eps)
        let x = cos(lam)
        let ra = JulianDate.normalizeDegrees(atan2(y, x) * rad2deg)
        return EquatorialCoordinate(rightAscensionDegrees: ra, declinationDegrees: dec)
    }

    static func equatorialToHorizontal(
        _ eq: EquatorialCoordinate,
        latitude: Double,
        longitude: Double,
        julianDate jd: Double
    ) -> HorizontalCoordinate {
        let lstDeg = JulianDate.localSiderealTimeDegrees(julianDate: jd, longitudeDegrees: longitude)
        let haRad = JulianDate.normalizeDegrees(lstDeg - eq.rightAscensionDegrees) * deg2rad
        let latRad = latitude * deg2rad
        let decRad = eq.declinationDegrees * deg2rad

        let sinAlt = sin(latRad) * sin(decRad) + cos(latRad) * cos(decRad) * cos(haRad)
        let altDeg = asin(max(-1.0, min(1.0, sinAlt))) * rad2deg

        // Azimuth clockwise from True North (0=N, 90=E, 180=S, 270=W)
        let azY = -sin(haRad)
        let azX = tan(decRad) * cos(latRad) - sin(latRad) * cos(haRad)
        let azDeg = JulianDate.normalizeDegrees(atan2(azY, azX) * rad2deg)

        return HorizontalCoordinate(altitudeDegrees: altDeg, azimuthDegrees: azDeg)
    }

    // MARK: - Sky Arcs (for AR Sky Overlay)

    static func skyPath(
        for body: CelestialBodyKind,
        around centerDate: Date,
        latitude: Double,
        longitude: Double,
        hoursBefore: Int = 5,
        hoursAfter: Int = 7
    ) -> [SkyArcPoint] {
        var points: [SkyArcPoint] = []
        let stepMinutes = 30
        let totalSteps = ((hoursBefore + hoursAfter) * 60) / stepMinutes
        for step in 0...totalSteps {
            let offsetSeconds = Double(-hoursBefore * 3600 + step * stepMinutes * 60)
            let sampleDate = centerDate.addingTimeInterval(offsetSeconds)
            let coord: HorizontalCoordinate
            switch body {
            case .sun:
                coord = sunPosition(date: sampleDate, latitude: latitude, longitude: longitude)
            case .moon:
                coord = moonPosition(date: sampleDate, latitude: latitude, longitude: longitude)
            case .galacticCore:
                coord = galacticCorePosition(date: sampleDate, latitude: latitude, longitude: longitude)
            }
            points.append(SkyArcPoint(id: step, date: sampleDate, coordinate: coord))
        }
        return points
    }

    // MARK: - Tonight Dashboard & Event Solvers

    static func tonightReport(
        date: Date = Date(),
        latitude: Double,
        longitude: Double
    ) -> TonightSkyReport {
        // Anchor a 24-hour night-centric window starting at local-solar ~12:00 PM
        let calendar = Calendar.current
        var components = calendar.dateComponents([.year, .month, .day], from: date)
        components.hour = 12
        components.minute = 0
        components.second = 0
        var windowStart = calendar.date(from: components) ?? date
        if date < windowStart {
            windowStart = windowStart.addingTimeInterval(-86_400)
        }

        let solarEvents = solveSolarEvents(windowStart: windowStart, latitude: latitude, longitude: longitude)
        let moonEvents = solveRiseSet(windowStart: windowStart, horizonDeg: -0.58) { d in
            moonPosition(date: d, latitude: latitude, longitude: longitude).altitudeDegrees
        }
        let coreEvents = solveRiseSet(windowStart: windowStart, horizonDeg: 0.0) { d in
            galacticCorePosition(date: d, latitude: latitude, longitude: longitude).altitudeDegrees
        }

        let moonPhaseNow = moonPhase(date: date)

        // Sample every 15 minutes across the 24h noon-to-noon night window (97 samples)
        var timeline: [SkyTimelineSample] = []
        var darkWindowDates: [Date] = []
        var darkMoonPenaltySum = 0.0
        var darkCount = 0

        for idx in 0...96 {
            let sampleDate = windowStart.addingTimeInterval(Double(idx) * 900.0)
            let sAlt = sunPosition(date: sampleDate, latitude: latitude, longitude: longitude).altitudeDegrees
            let mAlt = moonPosition(date: sampleDate, latitude: latitude, longitude: longitude).altitudeDegrees
            let cAlt = galacticCorePosition(date: sampleDate, latitude: latitude, longitude: longitude).altitudeDegrees

            let darkness = max(0.0, min(1.0, (-sAlt) / 18.0))
            timeline.append(SkyTimelineSample(
                id: idx,
                date: sampleDate,
                sunAltitude: sAlt,
                moonAltitude: mAlt,
                galacticCoreAltitude: cAlt,
                darknessScore: darkness
            ))

            if sAlt <= -12.0 {
                darkCount += 1
                let moonFactor = mAlt > 0 ? moonPhaseNow.illuminationFraction * min(1.0, mAlt / 35.0) : 0.0
                darkMoonPenaltySum += moonFactor
                if sAlt <= -16.0 && moonFactor < 0.35 {
                    darkWindowDates.append(sampleDate)
                }
            }
        }

        let avgMoonPenalty = darkCount > 0 ? (darkMoonPenaltySum / Double(darkCount)) : 0.0
        let moonInterference = max(0, min(100, Int((avgMoonPenalty * 100.0).rounded())))

        let bestStart = darkWindowDates.first ?? solarEvents.astronomicalDusk ?? solarEvents.sunset
        let bestEnd = darkWindowDates.last ?? solarEvents.astronomicalDawn ?? solarEvents.sunrise

        let summary: String
        if darkCount == 0 {
            summary = "Midnight sun / continuous twilight — best for golden & blue hour."
        } else if moonInterference <= 15 {
            summary = "Prime dark-sky night — ideal for Milky Way & deep star stacks."
        } else if moonInterference <= 45 {
            summary = "Low moon interference — great for wide-field stars & nightscapes."
        } else {
            summary = "Bright moonlight — ideal for Moon craters, star trails, and moonlit landscapes."
        }

        return TonightSkyReport(
            referenceDate: date,
            latitude: latitude,
            longitude: longitude,
            sunNow: sunPosition(date: date, latitude: latitude, longitude: longitude),
            moonNow: moonPosition(date: date, latitude: latitude, longitude: longitude),
            moonPhase: moonPhaseNow,
            galacticCoreNow: galacticCorePosition(date: date, latitude: latitude, longitude: longitude),
            solarEvents: solarEvents,
            moonEvents: moonEvents,
            galacticCoreEvents: coreEvents,
            timeline: timeline,
            bestWindowStart: bestStart,
            bestWindowEnd: bestEnd,
            moonInterferenceScore: moonInterference,
            skyConditionSummary: summary
        )
    }

    // MARK: - Root-Finding Helpers

    private static func solveSolarEvents(
        windowStart: Date,
        latitude: Double,
        longitude: Double
    ) -> SolarDayEvents {
        let altFn: (Date) -> Double = { d in
            sunPosition(date: d, latitude: latitude, longitude: longitude).altitudeDegrees
        }

        let sunset = findCrossing(windowStart: windowStart, targetAlt: -0.833, rising: false, altFn: altFn)
        let sunrise = findCrossing(windowStart: windowStart, targetAlt: -0.833, rising: true, altFn: altFn)
        let goldenEve = findCrossing(windowStart: windowStart, targetAlt: 6.0, rising: false, altFn: altFn)
        let goldenMorn = findCrossing(windowStart: windowStart, targetAlt: 6.0, rising: true, altFn: altFn)
        let blueEveEnd = findCrossing(windowStart: windowStart, targetAlt: -6.0, rising: false, altFn: altFn)
        let blueMornStart = findCrossing(windowStart: windowStart, targetAlt: -6.0, rising: true, altFn: altFn)
        let astroDusk = findCrossing(windowStart: windowStart, targetAlt: -18.0, rising: false, altFn: altFn)
        let astroDawn = findCrossing(windowStart: windowStart, targetAlt: -18.0, rising: true, altFn: altFn)

        return SolarDayEvents(
            sunrise: sunrise,
            sunset: sunset,
            goldenHourMorningEnd: goldenMorn,
            goldenHourEveningStart: goldenEve,
            blueHourMorningStart: blueMornStart,
            blueHourEveningEnd: blueEveEnd,
            astronomicalDawn: astroDawn,
            astronomicalDusk: astroDusk
        )
    }

    private static func solveRiseSet(
        windowStart: Date,
        horizonDeg: Double,
        altFn: (Date) -> Double
    ) -> RiseSetEvents {
        let rise = findCrossing(windowStart: windowStart, targetAlt: horizonDeg, rising: true, altFn: altFn)
        let set = findCrossing(windowStart: windowStart, targetAlt: horizonDeg, rising: false, altFn: altFn)

        var bestAlt = -90.0
        var bestDate: Date?
        for step in 0...144 {
            let d = windowStart.addingTimeInterval(Double(step) * 600.0)
            let alt = altFn(d)
            if alt > bestAlt {
                bestAlt = alt
                bestDate = d
            }
        }

        return RiseSetEvents(rise: rise, transit: bestDate, transitMaxAltitude: bestAlt, set: set)
    }

    private static func findCrossing(
        windowStart: Date,
        targetAlt: Double,
        rising: Bool,
        altFn: (Date) -> Double
    ) -> Date? {
        let stepSeconds = 600.0 // 10-minute coarse scan
        var prevDate = windowStart
        var prevVal = altFn(prevDate) - targetAlt

        for step in 1...144 {
            let currDate = windowStart.addingTimeInterval(Double(step) * stepSeconds)
            let currVal = altFn(currDate) - targetAlt
            let crossed = rising ? (prevVal <= 0 && currVal > 0) : (prevVal >= 0 && currVal < 0)
            if crossed {
                // Refine via 10 binary search iterations (~0.6 second precision)
                var lo = prevDate
                var hi = currDate
                var loVal = prevVal
                for _ in 0..<10 {
                    let mid = lo.addingTimeInterval(hi.timeIntervalSince(lo) * 0.5)
                    let midVal = altFn(mid) - targetAlt
                    if (loVal <= 0 && midVal <= 0) || (loVal >= 0 && midVal >= 0) {
                        lo = mid
                        loVal = midVal
                    } else {
                        hi = mid
                    }
                }
                return lo.addingTimeInterval(hi.timeIntervalSince(lo) * 0.5)
            }
            prevDate = currDate
            prevVal = currVal
        }
        return nil
    }

    private static func moonPhaseNameAndSymbol(fraction: Double) -> (String, String) {
        switch fraction {
        case 0.0..<0.03, 0.97...1.0:
            ("New Moon", "moonphase.new.moon")
        case 0.03..<0.22:
            ("Waxing Crescent", "moonphase.waxing.crescent")
        case 0.22..<0.28:
            ("First Quarter", "moonphase.first.quarter")
        case 0.28..<0.47:
            ("Waxing Gibbous", "moonphase.waxing.gibbous")
        case 0.47..<0.53:
            ("Full Moon", "moonphase.full.moon")
        case 0.53..<0.72:
            ("Waning Gibbous", "moonphase.waning.gibbous")
        case 0.72..<0.78:
            ("Last Quarter", "moonphase.last.quarter")
        default:
            ("Waning Crescent", "moonphase.waning.crescent")
        }
    }
}

enum CelestialBodyKind: String, Sendable, CaseIterable {
    case sun
    case moon
    case galacticCore
}
