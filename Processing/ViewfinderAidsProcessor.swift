import Accelerate
import CoreGraphics
import CoreImage
import CoreVideo
import Foundation
import Metal

struct HistogramSnapshot: Sendable, Equatable {
    let red: [Float]
    let green: [Float]
    let blue: [Float]
    let luma: [Float]
    let highlightClipPercent: Double
    let shadowClipPercent: Double

    static let empty = HistogramSnapshot(
        red: Array(repeating: 0, count: 64),
        green: Array(repeating: 0, count: 64),
        blue: Array(repeating: 0, count: 64),
        luma: Array(repeating: 0, count: 64),
        highlightClipPercent: 0,
        shadowClipPercent: 0
    )

    var hasHighlightClipping: Bool { highlightClipPercent >= 1.0 }
    var hasShadowClipping: Bool { shadowClipPercent >= 15.0 }
}

struct ViewfinderAnalysisSnapshot: Sendable {
    let histogram: HistogramSnapshot?
    let aidsOverlayImage: CGImage?
    let focusLoupeImage: CGImage?
}

/// Pure-Swift histogram binning and clipping math (100% unit-testable).
enum HistogramMath: Sendable {
    static func buildSnapshot(
        red256: [UInt],
        green256: [UInt],
        blue256: [UInt],
        targetBins: Int = 64
    ) -> HistogramSnapshot {
        guard red256.count == 256, green256.count == 256, blue256.count == 256, targetBins > 0 else {
            return .empty
        }

        let totalPixels = max(1, red256.reduce(0, +))
        let binsPerGroup = max(1, 256 / targetBins)

        var rBins = Array(repeating: Float(0), count: targetBins)
        var gBins = Array(repeating: Float(0), count: targetBins)
        var bBins = Array(repeating: Float(0), count: targetBins)
        var yBins = Array(repeating: Float(0), count: targetBins)

        var maxPeak: Float = 1

        for bin in 0..<targetBins {
            let start = bin * binsPerGroup
            let end = min(256, start + binsPerGroup)
            var rSum: UInt = 0
            var gSum: UInt = 0
            var bSum: UInt = 0
            for idx in start..<end {
                rSum += red256[idx]
                gSum += green256[idx]
                bSum += blue256[idx]
            }
            let rf = Float(rSum)
            let gf = Float(gSum)
            let bf = Float(bSum)
            let yf = 0.2126 * rf + 0.7152 * gf + 0.0722 * bf

            rBins[bin] = rf
            gBins[bin] = gf
            bBins[bin] = bf
            yBins[bin] = yf

            // Ignore extreme 0 and max bins when choosing scale so dark sky frames stay readable.
            if bin > 0 && bin < targetBins - 1 {
                maxPeak = max(maxPeak, rf, gf, bf, yf)
            }
        }

        let invPeak = 1.0 / max(1.0, maxPeak)
        for bin in 0..<targetBins {
            rBins[bin] = min(1.0, rBins[bin] * invPeak)
            gBins[bin] = min(1.0, gBins[bin] * invPeak)
            bBins[bin] = min(1.0, bBins[bin] * invPeak)
            yBins[bin] = min(1.0, yBins[bin] * invPeak)
        }

        let clippedHigh = (250..<256).reduce(UInt(0)) { acc, i in
            acc + max(red256[i], green256[i], blue256[i])
        }
        let clippedLow = (0..<4).reduce(UInt(0)) { acc, i in
            acc + min(red256[i], green256[i], blue256[i])
        }

        let highPct = min(100.0, (Double(clippedHigh) / Double(totalPixels)) * 100.0)
        let lowPct = min(100.0, (Double(clippedLow) / Double(totalPixels)) * 100.0)

        return HistogramSnapshot(
            red: rBins,
            green: gBins,
            blue: bBins,
            luma: yBins,
            highlightClipPercent: highPct,
            shadowClipPercent: lowPct
        )
    }
}

private struct MetalAidsParams {
    var enablePeaking: UInt32
    var enableZebras: UInt32
    var redNightMode: UInt32
    var peakingThreshold: Float
    var zebraThreshold: Float
    var phase: Float
}

/// Real-time vImage + Metal viewfinder frame analyzer producing histogram, focus peaking,
/// zebra stripes, and focus loupe magnifier crops without retaining frame buffers.
final class ViewfinderAidsProcessor: @unchecked Sendable {
    private let device: MTLDevice?
    private let commandQueue: MTLCommandQueue?
    private let pipelineState: MTLComputePipelineState?
    private let ciContext: CIContext
    private var textureCache: CVMetalTextureCache?
    private var overlayTexture: MTLTexture?
    private var zebraPhase: Float = 0

    init() {
        let mtlDevice = MTLCreateSystemDefaultDevice()
        self.device = mtlDevice
        self.commandQueue = mtlDevice?.makeCommandQueue()
        if let mtlDevice {
            self.ciContext = CIContext(mtlDevice: mtlDevice, options: [.cacheIntermediates: false])
            if let library = mtlDevice.makeDefaultLibrary(),
               let function = library.makeFunction(name: "viewfinderAidsKernel") {
                self.pipelineState = try? mtlDevice.makeComputePipelineState(function: function)
            } else {
                self.pipelineState = nil
            }
            var cache: CVMetalTextureCache?
            CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, mtlDevice, nil, &cache)
            self.textureCache = cache
        } else {
            self.ciContext = CIContext(options: [.cacheIntermediates: false])
            self.pipelineState = nil
        }
    }

    func analyze(
        pixelBuffer: CVPixelBuffer,
        config: ViewfinderAidsConfig,
        loupeCenterNormalized: CGPoint
    ) -> ViewfinderAnalysisSnapshot {
        let histogram: HistogramSnapshot? = config.showHistogram
            ? computeVImageHistogram(pixelBuffer: pixelBuffer)
            : nil

        let overlayImage: CGImage? = (config.focusPeakingEnabled || config.zebrasEnabled)
            ? renderMetalAidsOverlay(pixelBuffer: pixelBuffer, config: config)
            : nil

        let loupeImage: CGImage? = config.focusLoupeEnabled
            ? renderFocusLoupe(pixelBuffer: pixelBuffer, normalizedCenter: loupeCenterNormalized)
            : nil

        return ViewfinderAnalysisSnapshot(
            histogram: histogram,
            aidsOverlayImage: overlayImage,
            focusLoupeImage: loupeImage
        )
    }

    // MARK: - vImage SIMD Histogram

    private func computeVImageHistogram(pixelBuffer: CVPixelBuffer) -> HistogramSnapshot {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else {
            return .empty
        }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(pixelBuffer)

        var srcBuffer = vImage_Buffer(
            data: baseAddress,
            height: vImagePixelCount(height),
            width: vImagePixelCount(width),
            rowBytes: rowBytes
        )

        var histB = [vImagePixelCount](repeating: 0, count: 256)
        var histG = [vImagePixelCount](repeating: 0, count: 256)
        var histR = [vImagePixelCount](repeating: 0, count: 256)
        var histA = [vImagePixelCount](repeating: 0, count: 256)

        let err: vImage_Error = histB.withUnsafeMutableBufferPointer { bPtr in
            histG.withUnsafeMutableBufferPointer { gPtr in
                histR.withUnsafeMutableBufferPointer { rPtr in
                    histA.withUnsafeMutableBufferPointer { aPtr in
                        var histograms: [UnsafeMutablePointer<vImagePixelCount>?] = [
                            bPtr.baseAddress,
                            gPtr.baseAddress,
                            rPtr.baseAddress,
                            aPtr.baseAddress
                        ]
                        return vImageHistogramCalculation_ARGB8888(
                            &srcBuffer,
                            &histograms,
                            vImage_Flags(kvImageNoFlags)
                        )
                    }
                }
            }
        }

        guard err == kvImageNoError else { return .empty }

        return HistogramMath.buildSnapshot(
            red256: histR.map(UInt.init),
            green256: histG.map(UInt.init),
            blue256: histB.map(UInt.init),
            targetBins: 64
        )
    }

    // MARK: - Metal Focus Peaking + Zebra Stripes

    private func renderMetalAidsOverlay(
        pixelBuffer: CVPixelBuffer,
        config: ViewfinderAidsConfig
    ) -> CGImage? {
        guard let device,
              let commandQueue,
              let pipelineState,
              let textureCache else {
            return nil
        }

        let inW = CVPixelBufferGetWidth(pixelBuffer)
        let inH = CVPixelBufferGetHeight(pixelBuffer)
        guard inW > 16, inH > 16 else { return nil }

        var cvTexture: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            textureCache,
            pixelBuffer,
            nil,
            .bgra8Unorm,
            inW,
            inH,
            0,
            &cvTexture
        )
        guard status == kCVReturnSuccess,
              let cvTexture,
              let inputTexture = CVMetalTextureGetTexture(cvTexture) else {
            return nil
        }

        // Render overlay at half/capped resolution for crisp 15 Hz zero-jank performance.
        let maxDim = 540
        let scale = min(1.0, Double(maxDim) / Double(max(inW, inH)))
        let outW = max(32, Int((Double(inW) * scale).rounded()))
        let outH = max(32, Int((Double(inH) * scale).rounded()))

        if overlayTexture == nil || overlayTexture?.width != outW || overlayTexture?.height != outH {
            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba8Unorm,
                width: outW,
                height: outH,
                mipmapped: false
            )
            desc.usage = [.shaderWrite, .shaderRead]
            desc.storageMode = .shared
            overlayTexture = device.makeTexture(descriptor: desc)
        }

        guard let outTex = overlayTexture,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeComputeCommandEncoder() else {
            return nil
        }

        zebraPhase = (zebraPhase + 1.5).truncatingRemainder(dividingBy: 10.0)
        var params = MetalAidsParams(
            enablePeaking: config.focusPeakingEnabled ? 1 : 0,
            enableZebras: config.zebrasEnabled ? 1 : 0,
            redNightMode: config.redNightModeEnabled ? 1 : 0,
            peakingThreshold: 0.24,
            zebraThreshold: config.zebraThreshold,
            phase: zebraPhase
        )

        encoder.setComputePipelineState(pipelineState)
        encoder.setTexture(inputTexture, index: 0)
        encoder.setTexture(outTex, index: 1)
        encoder.setBytes(&params, length: MemoryLayout<MetalAidsParams>.stride, index: 0)

        let threadWidth = pipelineState.threadExecutionWidth
        let threadHeight = max(1, pipelineState.maxTotalThreadsPerThreadgroup / threadWidth)
        let threadsPerGroup = MTLSize(width: threadWidth, height: threadHeight, depth: 1)
        let threadsPerGrid = MTLSize(width: outW, height: outH, depth: 1)
        encoder.dispatchThreads(threadsPerGrid, threadsPerThreadgroup: threadsPerGroup)
        encoder.endEncoding()

        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()

        guard let ciImage = CIImage(
            mtlTexture: outTex,
            options: [.colorSpace: CGColorSpaceCreateDeviceRGB()]
        )?.oriented(.downMirrored) else {
            return nil
        }
        return ciContext.createCGImage(ciImage, from: CGRect(x: 0, y: 0, width: outW, height: outH))
    }

    // MARK: - 3.5x Focus Loupe Magnifier Crop

    private func renderFocusLoupe(
        pixelBuffer: CVPixelBuffer,
        normalizedCenter: CGPoint
    ) -> CGImage? {
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        let extent = ciImage.extent
        guard extent.width > 64, extent.height > 64 else { return nil }

        let cropSize = min(extent.width, extent.height) * 0.24
        let cx = max(0.15, min(0.85, normalizedCenter.x)) * extent.width
        // Flip Y for CoreImage bottom-left coordinate space
        let cy = (1.0 - max(0.15, min(0.85, normalizedCenter.y))) * extent.height

        let rawRect = CGRect(
            x: cx - cropSize * 0.5,
            y: cy - cropSize * 0.5,
            width: cropSize,
            height: cropSize
        )
        let clampedRect = rawRect.intersection(extent)
        guard !clampedRect.isEmpty else { return nil }

        return ciContext.createCGImage(ciImage, from: clampedRect)
    }
}
