import Foundation

/// Pure-Swift reference implementations of per-pixel statistical stacking operations.
/// Used both for CPU verification/unit tests and as the mathematical oracle for Metal kernels.
enum StackingMath: Sendable {
    static func mean(_ samples: [Double]) -> Double {
        guard !samples.isEmpty else { return 0 }
        let sum = samples.reduce(0, +)
        return sum / Double(samples.count)
    }

    static func median(_ samples: [Double]) -> Double {
        guard !samples.isEmpty else { return 0 }
        let sorted = samples.sorted()
        let mid = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[mid - 1] + sorted[mid]) * 0.5
        }
        return sorted[mid]
    }

    static func maximum(_ samples: [Double]) -> Double {
        samples.max() ?? 0
    }

    /// Iterative sigma-clipped mean to reject transient outliers such as satellites,
    /// aircraft trails, or cosmic-ray / hot-pixel spikes.
    static func sigmaClippedMean(
        _ samples: [Double],
        sigma: Double = 2.5,
        iterations: Int = 2
    ) -> Double {
        guard !samples.isEmpty else { return 0 }
        guard samples.count > 2, sigma > 0, iterations > 0 else {
            return mean(samples)
        }

        var working = samples
        for _ in 0..<iterations {
            guard working.count > 2 else { break }

            let center = median(working)
            let variance = working.reduce(0.0) { acc, value in
                let delta = value - center
                return acc + delta * delta
            } / Double(working.count)
            let standardDeviation = variance.squareRoot()

            if standardDeviation <= 1e-12 {
                break
            }

            let threshold = sigma * standardDeviation
            let filtered = working.filter { abs($0 - center) <= threshold }
            if filtered.isEmpty || filtered.count == working.count {
                break
            }
            working = filtered
        }

        return mean(working)
    }

    /// Streaming O(1)-memory Welford sigma-clipped mean matching `accumulateSigmaClippedKernel`.
    static func streamingWelfordSigmaClippedMean(
        _ samples: [Double],
        sigmaThreshold: Double = 2.5,
        floorSigma: Double = 0.015
    ) -> Double {
        guard !samples.isEmpty else { return 0 }
        var sum = 0.0
        var n = 0.0
        var runningMean = 0.0
        var m2 = 0.0

        for x in samples {
            if n < 0.5 {
                sum = x
                n = 1.0
                runningMean = x
                m2 = 0.0
                continue
            }

            let diff = x - runningMean
            var accept = true
            if n >= 4.0 {
                let variance = m2 / max(1.0, n - 1.0)
                let sigma = max(floorSigma, max(0.0, variance).squareRoot())
                if abs(diff) > sigmaThreshold * sigma {
                    accept = false
                }
            }

            if accept {
                n += 1.0
                sum += x
                let newMean = runningMean + diff / n
                m2 += diff * (x - newMean)
                runningMean = newMean
            }
        }

        return n > 0 ? sum / n : 0
    }

    /// Comet-trail lighten accumulation with per-frame exponential decay matching `accumulateLightenKernel`.
    static func cometTrailAccumulate(_ samples: [Double], decay: Double = 0.96) -> Double {
        guard let first = samples.first else { return 0 }
        var acc = first
        for value in samples.dropFirst() {
            acc = max(acc * decay, value)
        }
        return acc
    }
}
