import Foundation

/// Offline astronomical time primitives following Jean Meeus ("Astronomical Algorithms").
enum JulianDate: Sendable {
    /// J2000.0 epoch: 2000-01-01 12:00:00 TT/UTC.
    static let j2000: Double = 2_451_545.0

    /// Unix epoch 1970-01-01 00:00:00 UTC expressed as Julian Date.
    static let unixEpoch: Double = 2_440_587.5

    /// Seconds in one Julian day.
    static let secondsPerDay: Double = 86_400.0

    /// Converts a Foundation `Date` (UTC) to Julian Date.
    static func from(date: Date) -> Double {
        unixEpoch + (date.timeIntervalSince1970 / secondsPerDay)
    }

    /// Computes Julian Date directly from Gregorian calendar components in UTC.
    static func from(
        year: Int,
        month: Int,
        day: Int,
        hour: Int = 0,
        minute: Int = 0,
        second: Double = 0
    ) -> Double {
        var y = year
        var m = month
        if m <= 2 {
            y -= 1
            m += 12
        }
        let a = y / 100
        let b = 2 - a + (a / 4)
        let fractionalDay = Double(day)
            + (Double(hour) + (Double(minute) + second / 60.0) / 60.0) / 24.0

        let jd = floor(365.25 * Double(y + 4716))
            + floor(30.6001 * Double(m + 1))
            + fractionalDay
            + Double(b)
            - 1524.5
        return jd
    }

    /// Julian centuries elapsed since J2000.0.
    static func julianCenturiesSinceJ2000(_ jd: Double) -> Double {
        (jd - j2000) / 36_525.0
    }

    /// Greenwich Mean Sidereal Time in degrees [0, 360) using Meeus eq. 12.4.
    static func greenwichMeanSiderealTimeDegrees(julianDate jd: Double) -> Double {
        let t = julianCenturiesSinceJ2000(jd)
        let theta = 280.46061837
            + 360.98564736629 * (jd - j2000)
            + 0.000387933 * t * t
            - (t * t * t) / 38_710_000.0
        return normalizeDegrees(theta)
    }

    /// Local Mean Sidereal Time in degrees [0, 360). East longitude is positive.
    static func localSiderealTimeDegrees(julianDate jd: Double, longitudeDegrees: Double) -> Double {
        normalizeDegrees(greenwichMeanSiderealTimeDegrees(julianDate: jd) + longitudeDegrees)
    }

    static func normalizeDegrees(_ degrees: Double) -> Double {
        let remainder = degrees.truncatingRemainder(dividingBy: 360.0)
        return remainder < 0 ? remainder + 360.0 : remainder
    }
}
