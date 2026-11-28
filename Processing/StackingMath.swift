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
}
