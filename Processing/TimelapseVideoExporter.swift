import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import Photos

/// Streams progressive Star Trails frames directly to an on-disk H.264 MP4 timelapse file
/// using AVAssetWriter so long sessions never accumulate frames in RAM.
final class TimelapseVideoExporter: @unchecked Sendable {
    private let outputURL: URL
    private let width: Int
    private let height: Int
    private let fps: Int32
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var pixelAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var frameCount: Int64 = 0

    init(width: Int = 1280, height: Int = 720, fps: Int32 = 24) {
        let evenW = max(64, (width / 2) * 2)
        let evenH = max(64, (height / 2) * 2)
        self.width = evenW
        self.height = evenH
        self.fps = max(1, fps)
        self.outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("nocturne-timelapse-\(UUID().uuidString).mp4")
    }

    func append(cgImage: CGImage) {
        if writer == nil {
            setupWriter()
        }
        guard let videoInput,
              let pixelAdaptor,
              let pool = pixelAdaptor.pixelBufferPool,
              videoInput.isReadyForMoreMediaData else {
            return
        }

        var buffer: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer)
        guard status == kCVReturnSuccess, let pixelBuffer = buffer else { return }

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        if let base = CVPixelBufferGetBaseAddress(pixelBuffer) {
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            if let ctx = CGContext(
                data: base,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ) {
                ctx.interpolationQuality = .medium
                ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
        }
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])

        let presentationTime = CMTime(value: frameCount, timescale: fps)
        if pixelAdaptor.append(pixelBuffer, withPresentationTime: presentationTime) {
            frameCount += 1
        }
    }

    func finishAndSaveToPhotos() async -> URL? {
        guard let writer, let videoInput, frameCount >= 2 else {
            try? FileManager.default.removeItem(at: outputURL)
            return nil
        }

        videoInput.markAsFinished()
        await withCheckedContinuation { continuation in
            writer.finishWriting {
                continuation.resume()
            }
        }

        guard writer.status == .completed else {
            try? FileManager.default.removeItem(at: outputURL)
            return nil
        }

        let fileURL = outputURL
        let auth = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if auth == .authorized || auth == .limited {
            try? await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .video, fileURL: fileURL, options: nil)
            }
        }
        return fileURL
    }

    func cancel() {
        writer?.cancelWriting()
        try? FileManager.default.removeItem(at: outputURL)
    }

    private func setupWriter() {
        try? FileManager.default.removeItem(at: outputURL)
        guard let assetWriter = try? AVAssetWriter(outputURL: outputURL, fileType: .mp4) else {
            return
        }

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = true

        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: attrs
        )

        guard assetWriter.canAdd(input) else { return }
        assetWriter.add(input)
        assetWriter.startWriting()
        assetWriter.startSession(atSourceTime: .zero)

        self.writer = assetWriter
        self.videoInput = input
        self.pixelAdaptor = adaptor
    }
}
