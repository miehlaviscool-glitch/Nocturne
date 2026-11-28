import CoreVideo
import Foundation

struct TransientDetectionReading: Sendable, Equatable {
    let meanLuma: Double
    let deltaLuma: Double
    let peakSpikePixels: Int
    let triggered: Bool
}

/// Real-time frame-differencing detector for Lightning bolts (global/local flash spikes)
/// and Meteor streaks (localized high-contrast bright trails between consecutive frames).
struct TransientEventDetector: Sendable {
    private var previousGrid: [Float] = []
    private var previousMeanLuma: Double = 0
    private let gridWidth: Int
    private let gridHeight: Int

    init(gridWidth: Int = 32, gridHeight: Int = 32) {
        self.gridWidth = max(8, gridWidth)
        self.gridHeight = max(8, gridHeight)
    }

    mutating func reset() {
        previousGrid.removeAll()
        previousMeanLuma = 0
    }

    /// Evaluates a downsampled normalized luma grid [0, 1] for lightning brightness spikes.
    mutating func evaluateLightning(
        lumaGrid: [Float],
        globalDeltaThreshold: Double = 0.08,
        localSpikeThreshold: Float = 0.30,
        minSpikeCells: Int = 4
    ) -> TransientDetectionReading {
        guard !lumaGrid.isEmpty else {
            return TransientDetectionReading(meanLuma: 0, deltaLuma: 0, peakSpikePixels: 0, triggered: false)
        }

        let mean = lumaGrid.reduce(0.0) { $0 + Double($1) } / Double(lumaGrid.count)
        guard previousGrid.count == lumaGrid.count else {
            previousGrid = lumaGrid
            previousMeanLuma = mean
            return TransientDetectionReading(meanLuma: mean, deltaLuma: 0, peakSpikePixels: 0, triggered: false)
        }

        let delta = mean - previousMeanLuma
        var spikeCells = 0
        for i in 0..<lumaGrid.count {
            if (lumaGrid[i] - previousGrid[i]) >= localSpikeThreshold {
                spikeCells += 1
            }
        }

        let triggered = delta >= globalDeltaThreshold || spikeCells >= minSpikeCells
        previousGrid = lumaGrid
        previousMeanLuma = mean

        return TransientDetectionReading(
            meanLuma: mean,
            deltaLuma: max(0, delta),
            peakSpikePixels: spikeCells,
            triggered: triggered
        )
    }

    /// Evaluates a downsampled luma grid for localized meteor streaks (bright transient cells
    /// WITHOUT whole-frame flash illumination like a car headlight or lightning).
    mutating func evaluateMeteorStreak(
        lumaGrid: [Float],
        cellDeltaThreshold: Float = 0.24,
        minStreakCells: Int = 2,
        maxGlobalDelta: Double = 0.06
    ) -> TransientDetectionReading {
        guard !lumaGrid.isEmpty else {
            return TransientDetectionReading(meanLuma: 0, deltaLuma: 0, peakSpikePixels: 0, triggered: false)
        }

        let mean = lumaGrid.reduce(0.0) { $0 + Double($1) } / Double(lumaGrid.count)
        guard previousGrid.count == lumaGrid.count else {
            previousGrid = lumaGrid
            previousMeanLuma = mean
            return TransientDetectionReading(meanLuma: mean, deltaLuma: 0, peakSpikePixels: 0, triggered: false)
        }

        let globalDelta = abs(mean - previousMeanLuma)
        var hotCells = 0
        for i in 0..<lumaGrid.count {
            if (lumaGrid[i] - previousGrid[i]) >= cellDeltaThreshold {
                hotCells += 1
            }
        }

        let triggered = (hotCells >= minStreakCells) && (globalDelta <= maxGlobalDelta)
        previousGrid = lumaGrid
        previousMeanLuma = mean

        return TransientDetectionReading(
            meanLuma: mean,
            deltaLuma: globalDelta,
            peakSpikePixels: hotCells,
            triggered: triggered
        )
    }

    /// Fast BGRA CVPixelBuffer sampler producing a compact normalized luma grid with zero heap churn.
    static func sampleLumaGrid(
        from pixelBuffer: CVPixelBuffer,
        gridWidth: Int = 32,
        gridHeight: Int = 32
    ) -> [Float] {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return [] }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(pixelBuffer)
        guard width >= gridWidth, height >= gridHeight else { return [] }

        let bytes = base.assumingMemoryBound(to: UInt8.self)
        var grid = [Float](repeating: 0, count: gridWidth * gridHeight)
        let inv255: Float = 1.0 / 255.0

        for gy in 0..<gridHeight {
            let py = (gy * height) / gridHeight
            let rowPtr = bytes + py * rowBytes
            for gx in 0..<gridWidth {
                let px = (gx * width) / gridWidth
                let offset = px * 4
                let b = Float(rowPtr[offset])
                let g = Float(rowPtr[offset + 1])
                let r = Float(rowPtr[offset + 2])
                grid[gy * gridWidth + gx] = (0.2126 * r + 0.7152 * g + 0.0722 * b) * inv255
            }
        }
        return grid
    }
}
