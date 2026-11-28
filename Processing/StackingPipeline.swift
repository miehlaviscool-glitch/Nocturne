import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Metal
import UniformTypeIdentifiers

// MARK: - Stacking Configuration & Progress Models

enum StackingQualityPreference: String, Codable, Sendable, CaseIterable, Identifiable {
    case fast = "Fast"
    case balanced = "Balanced"
    case maximum = "Maximum"

    var id: String { rawValue }

    var maxWorkingDimension: Int {
        switch self {
        case .fast: 2048
        case .balanced: 3024
        case .maximum: 4032
        }
    }
}

struct StackingJobConfig: Sendable, Equatable {
    var mode: StackMode
    var targetFrames: Int
    var alignment: AlignmentMode
    var useDarkFrame: Bool = false
    var hotPixelRemoval: Bool = true
    var sigmaThreshold: Double = 2.5
    var cometDecay: Float = 0.965
    var luckyKeepFraction: Double? = nil
    var sharpenAmount: Float = 0.0
    var noiseReductionAmount: Float = 0.25
    var contrastBoost: Float = 0.1
    var dehazeAmount: Float = 0.0
    var export16BitTIFF: Bool = false
    var quality: StackingQualityPreference = .balanced
    var hdrBracketEVs: [Float] = [-2.0, 0.0, 2.0]
}

enum StackingPhase: Equatable, Sendable {
    case idle
    case waitingForDarkFrame
    case capturingDarkFrame
    case stacking
    case finalizing
    case completed
    case cancelled
    case failed(String)

    var label: String {
        switch self {
        case .idle: "Ready"
        case .waitingForDarkFrame: "Cover Lens for Dark Frame"
        case .capturingDarkFrame: "Capturing Dark Frame…"
        case .stacking: "Stacking Frames…"
        case .finalizing: "Finalizing 16-bit Stack…"
        case .completed: "Stack Saved"
        case .cancelled: "Cancelled"
        case .failed(let msg): msg
        }
    }
}

struct StackingProgressState: Sendable {
    var phase: StackingPhase = .idle
    var framesCaptured: Int = 0
    var framesAccepted: Int = 0
    var framesRejectedLucky: Int = 0
    var targetFrames: Int = 1
    var estimatedSecondsRemaining: Double = 0
    var lastSharpnessScore: Double = 0
    var livePreview: CGImage?
    var activeModeName: String = ""

    var progressFraction: Double {
        guard targetFrames > 0 else { return 0 }
        return min(1.0, Double(framesCaptured) / Double(targetFrames))
    }

    var isActive: Bool {
        switch phase {
        case .waitingForDarkFrame, .capturingDarkFrame, .stacking, .finalizing:
            true
        default:
            false
        }
    }
}

struct StackedOutputPayload: Sendable {
    let heifData: Data
    let tiff16BitData: Data?
    let previewImage: CGImage
    let framesAccepted: Int
    let framesRejectedLucky: Int
    let mode: StackMode
}

enum StackingPipelineError: LocalizedError, Sendable {
    case metalUnavailable
    case shaderMissing(String)
    case noFramesAccumulated
    case exportFailed

    var errorDescription: String? {
        switch self {
        case .metalUnavailable:
            "Metal GPU device is unavailable on this hardware."
        case .shaderMissing(let name):
            "Metal stacking shader '\(name)' could not be loaded."
        case .noFramesAccumulated:
            "No frames were accepted into the stack."
        case .exportFailed:
            "Failed to encode final 16-bit stacked image."
        }
    }
}

// MARK: - Metal Uniform Structs (matching StackingShaders.metal layout)

private struct CalibrationUniforms {
    var hasDarkFrame: UInt32
    var removeHotPixels: UInt32
    var hotPixelThreshold: Float
}

private struct AccumulateUniforms {
    var frameIndex: UInt32
    var sigmaThreshold: Float
    var cometDecay: Float
}

private struct FinalizeUniforms {
    var mode: UInt32
    var sharpenAmount: Float
    var noiseReductionAmount: Float
    var contrastBoost: Float
    var dehazeAmount: Float
}

// MARK: - Streaming O(1)-Memory Metal Stacker

/// Streams incoming full-resolution frames directly into persistent GPU floating-point accumulators.
/// Memory usage stays constant regardless of whether stacking 5 frames or 200 frames.
final class StreamingMetalStacker: @unchecked Sendable {
    private let config: StackingJobConfig
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let ciContext: CIContext

    private let calibratePipeline: MTLComputePipelineState
    private let meanPipeline: MTLComputePipelineState
    private let sigmaPipeline: MTLComputePipelineState
    private let medianPipeline: MTLComputePipelineState
    private let lightenPipeline: MTLComputePipelineState
    private let hdrPipeline: MTLComputePipelineState
    private let finalizePipeline: MTLComputePipelineState

    private let aligner: FrameAlignmentEngine

    private var width: Int = 0
    private var height: Int = 0
    private var incomingTex: MTLTexture?
    private var calibratedTex: MTLTexture?
    private var darkFrameTex: MTLTexture?
    private var accumTexA: MTLTexture?
    private var accumTexB: MTLTexture?
    private var finalOutputTex: MTLTexture?

    private var hasDarkFrame = false
    private(set) var framesCaptured: Int = 0
    private(set) var framesAccepted: Int = 0
    private(set) var framesRejectedLucky: Int = 0
    private var sharpnessHistory: [Double] = []

    init(config: StackingJobConfig) throws {
        guard let mtlDevice = MTLCreateSystemDefaultDevice(),
              let queue = mtlDevice.makeCommandQueue(),
              let library = mtlDevice.makeDefaultLibrary() else {
            throw StackingPipelineError.metalUnavailable
        }

        func makePipe(_ name: String) throws -> MTLComputePipelineState {
            guard let fn = library.makeFunction(name: name) else {
                throw StackingPipelineError.shaderMissing(name)
            }
            return try mtlDevice.makeComputePipelineState(function: fn)
        }

        self.config = config
        self.device = mtlDevice
        self.commandQueue = queue
        self.ciContext = CIContext(mtlDevice: mtlDevice, options: [.cacheIntermediates: false])
        self.aligner = FrameAlignmentEngine(mode: config.alignment)

        self.calibratePipeline = try makePipe("calibrateFrameKernel")
        self.meanPipeline = try makePipe("accumulateMeanKernel")
        self.sigmaPipeline = try makePipe("accumulateSigmaClippedKernel")
        self.medianPipeline = try makePipe("accumulateOnlineMedianKernel")
        self.lightenPipeline = try makePipe("accumulateLightenKernel")
        self.hdrPipeline = try makePipe("accumulateExposureFusionKernel")
        self.finalizePipeline = try makePipe("finalizeStackKernel")
    }

    func setDarkFrame(_ darkCGImage: CGImage) {
        let prepared = scaledCIImage(from: darkCGImage)
        ensureTextures(width: Int(prepared.extent.width), height: Int(prepared.extent.height))
        guard let darkTex = darkFrameTex else { return }
        render(ciImage: prepared, into: darkTex)
        hasDarkFrame = true
    }

    /// Streams one captured frame through lucky-imaging filtering, alignment, dark subtraction,
    /// hot-pixel removal, and GPU accumulation, returning an optional lightweight live preview.
    func ingestFrame(_ cgImage: CGImage, renderPreview: Bool) -> (accepted: Bool, sharpness: Double, preview: CGImage?) {
        framesCaptured += 1

        // 1. Optional Lucky Imaging sharpness gate (online adaptive quantile — zero frame retention)
        var sharpness = 0.0
        if let keepFraction = config.luckyKeepFraction, keepFraction > 0 && keepFraction < 1.0 {
            sharpness = SharpnessScorer.score(cgImage: cgImage)
            sharpnessHistory.append(sharpness)

            if sharpnessHistory.count >= 5 {
                let sorted = sharpnessHistory.sorted()
                let cutoffIndex = Int(Double(sorted.count) * (1.0 - keepFraction))
                let clampedIndex = max(0, min(sorted.count - 1, cutoffIndex))
                let threshold = sorted[clampedIndex]
                if sharpness < threshold && framesAccepted >= 2 {
                    framesRejectedLucky += 1
                    return (false, sharpness, nil)
                }
            }
        }

        // 2. Align against reference frame
        let baseCI: CIImage
        if framesAccepted == 0 {
            aligner.setReference(cgImage)
            baseCI = scaledCIImage(from: cgImage)
        } else {
            let aligned = aligner.align(cgImage)
            baseCI = scaledCIImage(from: aligned)
        }

        let targetW = Int(baseCI.extent.width)
        let targetH = Int(baseCI.extent.height)
        ensureTextures(width: targetW, height: targetH)

        guard let incomingTex,
              let calibratedTex,
              let darkFrameTex,
              let accumTexA,
              let accumTexB,
              let commandBuffer = commandQueue.makeCommandBuffer() else {
            return (false, sharpness, nil)
        }

        render(ciImage: baseCI, into: incomingTex)

        // 3. Dark-frame subtraction + hot-pixel suppression pass
        if let encoder = commandBuffer.makeComputeCommandEncoder() {
            var cal = CalibrationUniforms(
                hasDarkFrame: hasDarkFrame ? 1 : 0,
                removeHotPixels: config.hotPixelRemoval ? 1 : 0,
                hotPixelThreshold: 0.22
            )
            encoder.setComputePipelineState(calibratePipeline)
            encoder.setTexture(incomingTex, index: 0)
            encoder.setTexture(darkFrameTex, index: 1)
            encoder.setTexture(calibratedTex, index: 2)
            encoder.setBytes(&cal, length: MemoryLayout<CalibrationUniforms>.stride, index: 0)
            dispatch(encoder: encoder, pipeline: calibratePipeline, width: width, height: height)
            encoder.endEncoding()
        }

        // 4. Mode-specific streaming accumulation pass
        if let encoder = commandBuffer.makeComputeCommandEncoder() {
            var accParams = AccumulateUniforms(
                frameIndex: UInt32(framesAccepted),
                sigmaThreshold: Float(config.sigmaThreshold),
                cometDecay: config.mode == .cometTrails ? config.cometDecay : 1.0
            )

            switch config.mode {
            case .singleFrame, .mean:
                encoder.setComputePipelineState(meanPipeline)
                encoder.setTexture(calibratedTex, index: 0)
                encoder.setTexture(accumTexA, index: 1)
                encoder.setTexture(accumTexB, index: 2)
                dispatch(encoder: encoder, pipeline: meanPipeline, width: width, height: height)

            case .sigmaClippedMean:
                encoder.setComputePipelineState(sigmaPipeline)
                encoder.setTexture(calibratedTex, index: 0)
                encoder.setTexture(accumTexA, index: 1)
                encoder.setTexture(accumTexB, index: 2)
                encoder.setBytes(&accParams, length: MemoryLayout<AccumulateUniforms>.stride, index: 0)
                dispatch(encoder: encoder, pipeline: sigmaPipeline, width: width, height: height)

            case .median:
                encoder.setComputePipelineState(medianPipeline)
                encoder.setTexture(calibratedTex, index: 0)
                encoder.setTexture(accumTexA, index: 1)
                encoder.setBytes(&accParams, length: MemoryLayout<AccumulateUniforms>.stride, index: 0)
                dispatch(encoder: encoder, pipeline: medianPipeline, width: width, height: height)

            case .lightenMax, .cometTrails:
                encoder.setComputePipelineState(lightenPipeline)
                encoder.setTexture(calibratedTex, index: 0)
                encoder.setTexture(accumTexA, index: 1)
                encoder.setBytes(&accParams, length: MemoryLayout<AccumulateUniforms>.stride, index: 0)
                dispatch(encoder: encoder, pipeline: lightenPipeline, width: width, height: height)

            case .hdrExposureFusion:
                encoder.setComputePipelineState(hdrPipeline)
                encoder.setTexture(calibratedTex, index: 0)
                encoder.setTexture(accumTexA, index: 1)
                encoder.setTexture(accumTexB, index: 2)
                dispatch(encoder: encoder, pipeline: hdrPipeline, width: width, height: height)
            }
            encoder.endEncoding()
        }

        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        framesAccepted += 1

        let preview: CGImage? = renderPreview ? renderLivePreviewImage() : nil
        return (true, sharpness, preview)
    }

    /// Runs the final normalization + noise reduction + sharpening + dehaze shader into a
    /// 16-bit RGBA output and encodes HEIF + optional 16-bit TIFF.
    func finalize() throws -> StackedOutputPayload {
        guard framesAccepted > 0,
              let accumTexA,
              let accumTexB,
              let finalOutputTex,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeComputeCommandEncoder() else {
            throw StackingPipelineError.noFramesAccumulated
        }

        let directMode: UInt32 = (config.mode == .lightenMax || config.mode == .cometTrails || config.mode == .median) ? 1 : 0
        var fin = FinalizeUniforms(
            mode: directMode,
            sharpenAmount: config.sharpenAmount,
            noiseReductionAmount: config.noiseReductionAmount,
            contrastBoost: config.contrastBoost,
            dehazeAmount: config.dehazeAmount
        )

        encoder.setComputePipelineState(finalizePipeline)
        encoder.setTexture(accumTexA, index: 0)
        encoder.setTexture(accumTexB, index: 1)
        encoder.setTexture(finalOutputTex, index: 2)
        encoder.setBytes(&fin, length: MemoryLayout<FinalizeUniforms>.stride, index: 0)
        dispatch(encoder: encoder, pipeline: finalizePipeline, width: width, height: height)
        encoder.endEncoding()

        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()

        let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        guard let outputCI = CIImage(
            mtlTexture: finalOutputTex,
            options: [.colorSpace: colorSpace]
        )?.oriented(.downMirrored) else {
            throw StackingPipelineError.exportFailed
        }

        let extent = CGRect(x: 0, y: 0, width: width, height: height)
        guard let cgImage16 = ciContext.createCGImage(
            outputCI,
            from: extent,
            format: .RGBAh,
            colorSpace: colorSpace
        ) else {
            throw StackingPipelineError.exportFailed
        }

        guard let heifData = Self.encodeImage(cgImage16, utType: .heic, quality: 0.96)
            ?? Self.encodeImage(cgImage16, utType: .jpeg, quality: 0.96) else {
            throw StackingPipelineError.exportFailed
        }

        let tiffData: Data? = config.export16BitTIFF
            ? Self.encodeImage(cgImage16, utType: .tiff, quality: 1.0)
            : nil

        let previewThumb = renderPreviewThumbnail(from: outputCI) ?? cgImage16

        return StackedOutputPayload(
            heifData: heifData,
            tiff16BitData: tiffData,
            previewImage: previewThumb,
            framesAccepted: framesAccepted,
            framesRejectedLucky: framesRejectedLucky,
            mode: config.mode
        )
    }

    // MARK: - GPU Texture & Encoding Helpers

    private func ensureTextures(width w: Int, height h: Int) {
        guard width != w || height != h || accumTexA == nil else { return }
        self.width = w
        self.height = h

        func makeTex(_ pixelFormat: MTLPixelFormat, usage: MTLTextureUsage) -> MTLTexture? {
            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: pixelFormat,
                width: w,
                height: h,
                mipmapped: false
            )
            desc.usage = usage
            desc.storageMode = .private
            return device.makeTexture(descriptor: desc)
        }

        incomingTex = makeTex(.rgba16Float, usage: [.shaderRead, .shaderWrite, .renderTarget])
        calibratedTex = makeTex(.rgba16Float, usage: [.shaderRead, .shaderWrite])
        darkFrameTex = makeTex(.rgba16Float, usage: [.shaderRead, .shaderWrite, .renderTarget])
        accumTexA = makeTex(.rgba32Float, usage: [.shaderRead, .shaderWrite])
        accumTexB = makeTex(.rgba32Float, usage: [.shaderRead, .shaderWrite])
        finalOutputTex = makeTex(.rgba16Float, usage: [.shaderRead, .shaderWrite])

        // Zero-initialize float accumulators via blit/clear pass
        if let commandBuffer = commandQueue.makeCommandBuffer() {
            let zeroPixels = [Float](repeating: 0, count: w * 4)
            let sharedDesc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba32Float,
                width: w,
                height: 1,
                mipmapped: false
            )
            sharedDesc.storageMode = .shared
            if let zeroRowTex = device.makeTexture(descriptor: sharedDesc),
               let blit = commandBuffer.makeBlitCommandEncoder(),
               let a = accumTexA,
               let b = accumTexB {
                zeroPixels.withUnsafeBytes { raw in
                    if let base = raw.baseAddress {
                        zeroRowTex.replace(
                            region: MTLRegionMake2D(0, 0, w, 1),
                            mipmapLevel: 0,
                            withBytes: base,
                            bytesPerRow: w * 16
                        )
                    }
                }
                for y in 0..<h {
                    blit.copy(
                        from: zeroRowTex, sourceSlice: 0, sourceLevel: 0,
                        sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                        sourceSize: MTLSize(width: w, height: 1, depth: 1),
                        to: a, destinationSlice: 0, destinationLevel: 0,
                        destinationOrigin: MTLOrigin(x: 0, y: y, z: 0)
                    )
                    blit.copy(
                        from: zeroRowTex, sourceSlice: 0, sourceLevel: 0,
                        sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                        sourceSize: MTLSize(width: w, height: 1, depth: 1),
                        to: b, destinationSlice: 0, destinationLevel: 0,
                        destinationOrigin: MTLOrigin(x: 0, y: y, z: 0)
                    )
                }
                blit.endEncoding()
            }
            commandBuffer.commit()
            commandBuffer.waitUntilCompleted()
        }
    }

    private func scaledCIImage(from cgImage: CGImage) -> CIImage {
        scaledCIImage(from: CIImage(cgImage: cgImage))
    }

    private func scaledCIImage(from ciImage: CIImage) -> CIImage {
        let maxDim = CGFloat(config.quality.maxWorkingDimension)
        let longest = max(ciImage.extent.width, ciImage.extent.height)
        guard longest > maxDim, longest > 0 else {
            return ciImage.transformed(
                by: CGAffineTransform(translationX: -ciImage.extent.origin.x, y: -ciImage.extent.origin.y)
            )
        }
        let scale = maxDim / longest
        let scaled = ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return scaled.transformed(
            by: CGAffineTransform(translationX: -scaled.extent.origin.x, y: -scaled.extent.origin.y)
        )
    }

    private func render(ciImage: CIImage, into texture: MTLTexture) {
        let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        guard let cmd = commandQueue.makeCommandBuffer() else { return }
        let flipped = ciImage.oriented(.downMirrored)
        ciContext.render(
            flipped,
            to: texture,
            commandBuffer: cmd,
            bounds: CGRect(x: 0, y: 0, width: texture.width, height: texture.height),
            colorSpace: colorSpace
        )
        cmd.commit()
        cmd.waitUntilCompleted()
    }

    private func renderLivePreviewImage() -> CGImage? {
        guard let accumTexA, let accumTexB, let finalOutputTex,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeComputeCommandEncoder() else {
            return nil
        }

        let directMode: UInt32 = (config.mode == .lightenMax || config.mode == .cometTrails || config.mode == .median) ? 1 : 0
        var fin = FinalizeUniforms(
            mode: directMode,
            sharpenAmount: 0,
            noiseReductionAmount: 0,
            contrastBoost: config.contrastBoost,
            dehazeAmount: config.dehazeAmount
        )
        encoder.setComputePipelineState(finalizePipeline)
        encoder.setTexture(accumTexA, index: 0)
        encoder.setTexture(accumTexB, index: 1)
        encoder.setTexture(finalOutputTex, index: 2)
        encoder.setBytes(&fin, length: MemoryLayout<FinalizeUniforms>.stride, index: 0)
        dispatch(encoder: encoder, pipeline: finalizePipeline, width: width, height: height)
        encoder.endEncoding()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()

        let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        guard let ci = CIImage(mtlTexture: finalOutputTex, options: [.colorSpace: colorSpace])?.oriented(.downMirrored) else {
            return nil
        }
        return renderPreviewThumbnail(from: ci)
    }

    private func renderPreviewThumbnail(from ciImage: CIImage) -> CGImage? {
        let maxPreview: CGFloat = 640
        let longest = max(ciImage.extent.width, ciImage.extent.height)
        let scale = longest > maxPreview ? (maxPreview / longest) : 1.0
        let scaled = ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return ciContext.createCGImage(scaled, from: scaled.extent)
    }

    private func dispatch(
        encoder: MTLComputeCommandEncoder,
        pipeline: MTLComputePipelineState,
        width: Int,
        height: Int
    ) {
        let tw = pipeline.threadExecutionWidth
        let th = max(1, pipeline.maxTotalThreadsPerThreadgroup / tw)
        encoder.dispatchThreads(
            MTLSize(width: width, height: height, depth: 1),
            threadsPerThreadgroup: MTLSize(width: tw, height: th, depth: 1)
        )
    }

    private static func encodeImage(_ cgImage: CGImage, utType: UTType, quality: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, utType.identifier as CFString, 1, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality
        ]
        CGImageDestinationAddImage(dest, cgImage, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }
}
