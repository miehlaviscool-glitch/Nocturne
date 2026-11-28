import CoreGraphics
import CoreImage
import Foundation
import simd
import Vision

// MARK: - Sharpness Scoring (Lucky Imaging)

enum SharpnessScorer: Sendable {
    /// Computes the variance of the 4-neighbor Laplacian on a normalized grayscale image [0, 1].
    /// Higher variance indicates crisper focus / steadier atmospheric seeing.
    static func laplacianVariance(luma: [Float], width: Int, height: Int) -> Double {
        guard width >= 3, height >= 3, luma.count >= width * height else { return 0 }

        var sum: Double = 0
        var sumSq: Double = 0
        var count: Int = 0

        for y in 1..<(height - 1) {
            let row = y * width
            let rowUp = (y - 1) * width
            let rowDown = (y + 1) * width
            for x in 1..<(width - 1) {
                let c = luma[row + x]
                let lap = Double(
                    -4.0 * c
                    + luma[row + x - 1]
                    + luma[row + x + 1]
                    + luma[rowUp + x]
                    + luma[rowDown + x]
                )
                sum += lap
                sumSq += lap * lap
                count += 1
            }
        }

        guard count > 0 else { return 0 }
        let mean = sum / Double(count)
        return max(0, (sumSq / Double(count)) - (mean * mean))
    }

    /// Downsamples a CGImage into a compact grayscale luma buffer and scores sharpness via Laplacian variance.
    static func score(cgImage: CGImage, analysisSize: Int = 256) -> Double {
        let width = min(analysisSize, cgImage.width)
        let height = min(analysisSize, cgImage.height)
        guard width >= 8, height >= 8 else { return 0 }

        var bytes = [UInt8](repeating: 0, count: width * height)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: &bytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return 0
        }
        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        let inv255: Float = 1.0 / 255.0
        let luma = bytes.map { Float($0) * inv255 }
        return laplacianVariance(luma: luma, width: width, height: height)
    }
}

// MARK: - Star Centroid Detection & Rigid 2D Astro Alignment

struct StarCentroid: Sendable, Equatable {
    let x: Double
    let y: Double
    let flux: Double
}

struct RigidTransform2D: Sendable, Equatable {
    let dx: Double
    let dy: Double
    let rotationRadians: Double
    let inlierCount: Int

    static let identity = RigidTransform2D(dx: 0, dy: 0, rotationRadians: 0, inlierCount: 0)

    /// Converts into an affine transform aligning a moving image onto the reference image around `center`.
    func affineTransform(around center: CGPoint) -> CGAffineTransform {
        var t = CGAffineTransform.identity
        t = t.translatedBy(x: center.x + dx, y: center.y + dy)
        t = t.rotated(by: rotationRadians)
        t = t.translatedBy(x: -center.x, y: -center.y)
        return t
    }
}

/// Custom offline star-centroid detector and rigid alignment matcher for astrophotography.
enum StarCentroidMatcher: Sendable {
    /// Detects up to `maxStars` local brightness peaks above `mean + sigmaFactor * stdDev`
    /// with 3x3 intensity-weighted sub-pixel centroiding.
    static func detectStars(
        luma: [Float],
        width: Int,
        height: Int,
        sigmaFactor: Double = 3.5,
        maxStars: Int = 40
    ) -> [StarCentroid] {
        guard width >= 7, height >= 7, luma.count >= width * height else { return [] }

        let n = Double(width * height)
        let mean = luma.reduce(0.0) { $0 + Double($1) } / n
        let variance = luma.reduce(0.0) { acc, v in
            let d = Double(v) - mean
            return acc + d * d
        } / n
        let threshold = mean + sigmaFactor * max(1e-4, variance.squareRoot())

        var candidates: [StarCentroid] = []
        for y in 2..<(height - 2) {
            let row = y * width
            for x in 2..<(width - 2) {
                let val = Double(luma[row + x])
                guard val > threshold else { continue }

                // Must be a strict/weak local maximum in 3x3 neighborhood
                var isPeak = true
                for dy in -1...1 where isPeak {
                    for dx in -1...1 where !(dx == 0 && dy == 0) {
                        if Double(luma[(y + dy) * width + (x + dx)]) > val {
                            isPeak = false
                            break
                        }
                    }
                }
                guard isPeak else { continue }

                // Sub-pixel 3x3 intensity-weighted centroid above background mean
                var wSum = 0.0
                var xSum = 0.0
                var ySum = 0.0
                for dy in -1...1 {
                    for dx in -1...1 {
                        let px = Double(luma[(y + dy) * width + (x + dx)]) - mean
                        if px > 0 {
                            wSum += px
                            xSum += px * Double(x + dx)
                            ySum += px * Double(y + dy)
                        }
                    }
                }
                if wSum > 0 {
                    candidates.append(StarCentroid(x: xSum / wSum, y: ySum / wSum, flux: wSum))
                }
            }
        }

        // Suppress stars too close together (non-maximum suppression radius 4 px)
        let sorted = candidates.sorted { $0.flux > $1.flux }
        var kept: [StarCentroid] = []
        for star in sorted {
            let tooClose = kept.contains { existing in
                let dx = existing.x - star.x
                let dy = existing.y - star.y
                return (dx * dx + dy * dy) < 16.0
            }
            if !tooClose {
                kept.append(star)
                if kept.count >= maxStars { break }
            }
        }
        return kept
    }

    /// Estimates the rigid 2D transform (translation + small field rotation) that maps
    /// `moving` star centroids onto `reference` star centroids using pairwise offset consensus
    /// followed by least-squares Kabsch/Procrustes refinement.
    static func estimateTransform(
        reference: [StarCentroid],
        moving: [StarCentroid],
        center: CGPoint,
        maxSearchRadius: Double = 64.0,
        inlierTolerance: Double = 2.5
    ) -> RigidTransform2D {
        guard reference.count >= 3, moving.count >= 3 else {
            return .identity
        }

        // 1. Vote on candidate translations (ref - mov) with 2 px quantization
        struct ShiftKey: Hashable { let bx: Int; let by: Int }
        var buckets: [ShiftKey: [(dx: Double, dy: Double)]] = [:]
        let radiusSq = maxSearchRadius * maxSearchRadius

        for r in reference {
            for m in moving {
                let dx = r.x - m.x
                let dy = r.y - m.y
                if dx * dx + dy * dy <= radiusSq {
                    let key = ShiftKey(bx: Int((dx * 0.5).rounded()), by: Int((dy * 0.5).rounded()))
                    buckets[key, default: []].append((dx, dy))
                }
            }
        }

        guard let bestBucket = buckets.max(by: { $0.value.count < $1.value.count }),
              bestBucket.value.count >= 2 else {
            return .identity
        }

        let coarseDx = bestBucket.value.map(\.dx).reduce(0, +) / Double(bestBucket.value.count)
        let coarseDy = bestBucket.value.map(\.dy).reduce(0, +) / Double(bestBucket.value.count)

        // 2. Match inlier star pairs near the coarse translation
        var pairs: [(ref: StarCentroid, mov: StarCentroid)] = []
        let tolSq = (inlierTolerance * 2.0) * (inlierTolerance * 2.0)

        for m in moving {
            let px = m.x + coarseDx
            let py = m.y + coarseDy
            if let nearest = reference.min(by: {
                let d0 = ($0.x - px) * ($0.x - px) + ($0.y - py) * ($0.y - py)
                let d1 = ($1.x - px) * ($1.x - px) + ($1.y - py) * ($1.y - py)
                return d0 < d1
            }) {
                let dSq = (nearest.x - px) * (nearest.x - px) + (nearest.y - py) * (nearest.y - py)
                if dSq <= tolSq {
                    pairs.append((nearest, m))
                }
            }
        }

        guard pairs.count >= 2 else {
            return RigidTransform2D(dx: coarseDx, dy: coarseDy, rotationRadians: 0, inlierCount: pairs.count)
        }

        // 3. Solve exact 2D rigid Kabsch/Procrustes rotation & translation around `center`
        let invN = 1.0 / Double(pairs.count)
        let refMeanX = pairs.reduce(0.0) { $0 + $1.ref.x } * invN
        let refMeanY = pairs.reduce(0.0) { $0 + $1.ref.y } * invN
        let movMeanX = pairs.reduce(0.0) { $0 + $1.mov.x } * invN
        let movMeanY = pairs.reduce(0.0) { $0 + $1.mov.y } * invN

        var sCross = 0.0
        var cDot = 0.0
        for pair in pairs {
            let rx = pair.ref.x - refMeanX
            let ry = pair.ref.y - refMeanY
            let mx = pair.mov.x - movMeanX
            let my = pair.mov.y - movMeanY
            cDot += mx * rx + my * ry
            sCross += mx * ry - my * rx
        }

        let theta = atan2(sCross, cDot)
        // Clamp unrealistically large rotation for short astro exposures (< 8 degrees)
        let clampedTheta = abs(theta) <= (8.0 * .pi / 180.0) ? theta : 0.0
        let cosT = cos(clampedTheta)
        let sinT = sin(clampedTheta)

        // Translation about `center`: R(movMean - center) + center + (dx, dy) = refMean
        let dmX = movMeanX - center.x
        let dmY = movMeanY - center.y
        let rotX = cosT * dmX - sinT * dmY
        let rotY = sinT * dmX + cosT * dmY
        let finalDx = refMeanX - (center.x + rotX)
        let finalDy = refMeanY - (center.y + rotY)

        return RigidTransform2D(
            dx: finalDx,
            dy: finalDy,
            rotationRadians: clampedTheta,
            inlierCount: pairs.count
        )
    }
}

// MARK: - Unified Frame Alignment Engine (Vision + Star Centroid)

final class FrameAlignmentEngine: @unchecked Sendable {
    private let mode: AlignmentMode
    private var referenceCGImage: CGImage?
    private var referenceStars: [StarCentroid] = []
    private let starAnalysisSize = 512

    init(mode: AlignmentMode) {
        self.mode = mode
    }

    func setReference(_ image: CGImage) {
        referenceCGImage = image
        if mode == .starCentroid {
            referenceStars = Self.extractStars(from: image, maxDimension: starAnalysisSize)
        }
    }

    /// Returns an aligned `CIImage` warped onto the reference image's pixel coordinate frame.
    func align(_ movingImage: CGImage) -> CIImage {
        let baseCI = CIImage(cgImage: movingImage)
        guard mode != .none, let reference = referenceCGImage else {
            return baseCI
        }

        switch mode {
        case .none:
            return baseCI

        case .translational:
            let request = VNTranslationalImageRegistrationRequest(targetedCGImage: movingImage)
            let handler = VNImageRequestHandler(cgImage: reference, options: [:])
            try? handler.perform([request])
            if let obs = request.results?.first {
                let transform = obs.alignmentTransform.inverted()
                return baseCI.transformed(by: transform).cropped(to: baseCI.extent)
            }
            return baseCI

        case .homographic:
            let request = VNHomographicImageRegistrationRequest(targetedCGImage: movingImage)
            let handler = VNImageRequestHandler(cgImage: reference, options: [:])
            try? handler.perform([request])
            if let obs = request.results?.first {
                let m = obs.warpTransform.inverse
                // Apply homographic perspective warp via CIPerspectiveTransform when near-valid
                let w = Float(movingImage.width)
                let h = Float(movingImage.height)
                func warp(_ x: Float, _ y: Float) -> CGPoint {
                    let v = simd_mul(m, SIMD3<Float>(x, y, 1))
                    let z = abs(v.z) > 1e-5 ? v.z : 1
                    return CGPoint(x: Double(v.x / z), y: Double(v.y / z))
                }
                if let filter = CIFilter(name: "CIPerspectiveTransform") {
                    filter.setValue(baseCI, forKey: kCIInputImageKey)
                    filter.setValue(CIVector(cgPoint: warp(0, 0)), forKey: "inputBottomLeft")
                    filter.setValue(CIVector(cgPoint: warp(w, 0)), forKey: "inputBottomRight")
                    filter.setValue(CIVector(cgPoint: warp(0, h)), forKey: "inputTopLeft")
                    filter.setValue(CIVector(cgPoint: warp(w, h)), forKey: "inputTopRight")
                    if let out = filter.outputImage {
                        return out.cropped(to: baseCI.extent)
                    }
                }
            }
            return baseCI

        case .starCentroid:
            guard referenceStars.count >= 3 else { return baseCI }
            let movingStars = Self.extractStars(from: movingImage, maxDimension: starAnalysisSize)
            let scaleX = Double(movingImage.width) / Double(min(starAnalysisSize, movingImage.width))
            let scaleY = Double(movingImage.height) / Double(min(starAnalysisSize, movingImage.height))
            let analysisCenter = CGPoint(
                x: Double(min(starAnalysisSize, movingImage.width)) * 0.5,
                y: Double(min(starAnalysisSize, movingImage.height)) * 0.5
            )
            let transformSmall = StarCentroidMatcher.estimateTransform(
                reference: referenceStars,
                moving: movingStars,
                center: analysisCenter
            )
            guard transformSmall.inlierCount >= 2 else { return baseCI }
            let fullCenter = CGPoint(x: Double(movingImage.width) * 0.5, y: Double(movingImage.height) * 0.5)
            // Flip dy for CoreImage bottom-left Y axis
            let fullTransform = RigidTransform2D(
                dx: transformSmall.dx * scaleX,
                dy: -transformSmall.dy * scaleY,
                rotationRadians: -transformSmall.rotationRadians,
                inlierCount: transformSmall.inlierCount
            )
            return baseCI
                .transformed(by: fullTransform.affineTransform(around: fullCenter))
                .cropped(to: baseCI.extent)
        }
    }

    private static func extractStars(from cgImage: CGImage, maxDimension: Int) -> [StarCentroid] {
        let width = min(maxDimension, cgImage.width)
        let height = min(maxDimension, cgImage.height)
        guard width >= 16, height >= 16 else { return [] }

        var bytes = [UInt8](repeating: 0, count: width * height)
        let cs = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: &bytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return []
        }
        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        let inv255: Float = 1.0 / 255.0
        return StarCentroidMatcher.detectStars(
            luma: bytes.map { Float($0) * inv255 },
            width: width,
            height: height
        )
    }
}
