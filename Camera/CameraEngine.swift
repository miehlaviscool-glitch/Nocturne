import AudioToolbox
import AVFoundation
import CoreMedia
import Foundation
import ImageIO
import Observation
import UIKit
import UniformTypeIdentifiers

// MARK: - Still Photo Capture Delegate Bridge

private final class PhotoCaptureDelegateBridge: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var processedData: Data?
    private var processedUTType: UTType?
    private var rawData: Data?
    private var captureError: Error?
    private let location: GeoCoordinateSnapshot?
    private let lensName: String
    private let iso: Float
    private let shutterSeconds: Double
    private let onComplete: @Sendable (Result<CapturedPhotoPayload, Error>) -> Void

    init(
        location: GeoCoordinateSnapshot?,
        lensName: String,
        iso: Float,
        shutterSeconds: Double,
        onComplete: @escaping @Sendable (Result<CapturedPhotoPayload, Error>) -> Void
    ) {
        self.location = location
        self.lensName = lensName
        self.iso = iso
        self.shutterSeconds = shutterSeconds
        self.onComplete = onComplete
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        lock.lock()
        defer { lock.unlock() }

        if let error {
            captureError = error
            return
        }

        guard let data = photo.fileDataRepresentation() else { return }
        if photo.isRawPhoto {
            rawData = data
        } else {
            processedData = data
            // Infer UTType from file signature (JPEG starts with FF D8; otherwise HEIC)
            if data.count >= 2 && data[0] == 0xFF && data[1] == 0xD8 {
                processedUTType = .jpeg
            } else {
                processedUTType = .heic
            }
        }
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
        error: Error?
    ) {
        lock.lock()
        let finalError = error ?? captureError
        let finalProcessed = processedData
        let finalUTType = processedUTType
        let finalRaw = rawData
        lock.unlock()

        if let finalError {
            onComplete(.failure(CameraEngineError.captureFailed(finalError.localizedDescription)))
            return
        }

        let payload = CapturedPhotoPayload(
            processedData: finalProcessed,
            processedUTType: finalUTType,
            rawData: finalRaw,
            captureDate: Date(),
            location: location,
            lensName: lensName,
            iso: iso,
            shutterSeconds: shutterSeconds
        )
        onComplete(.success(payload))
    }
}

// MARK: - Live Video Data Output Delegate (Histogram, Focus Peaking, Zebras, Loupe, Lightning)

private final class VideoFrameAnalysisBridge: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let processor = ViewfinderAidsProcessor()
    private let stateLock = NSLock()
    private var config = ViewfinderAidsConfig()
    private var loupeCenter = CGPoint(x: 0.5, y: 0.5)
    private var lightningArmed = false
    private var lightningThreshold: Double = 0.08
    private var lastLightningFireTime: CFAbsoluteTime = 0
    private var lightningDetector = TransientEventDetector(gridWidth: 24, gridHeight: 24)
    private var lastAnalyzedTime: CFAbsoluteTime = 0
    private var isBusy = false
    private let onSnapshot: @Sendable (ViewfinderAnalysisSnapshot) -> Void
    private let onLightningEvent: @Sendable (TransientDetectionReading) -> Void

    init(
        onSnapshot: @escaping @Sendable (ViewfinderAnalysisSnapshot) -> Void,
        onLightningEvent: @escaping @Sendable (TransientDetectionReading) -> Void
    ) {
        self.onSnapshot = onSnapshot
        self.onLightningEvent = onLightningEvent
    }

    func update(config: ViewfinderAidsConfig, loupeCenter: CGPoint) {
        stateLock.lock()
        self.config = config
        self.loupeCenter = loupeCenter
        stateLock.unlock()
    }

    func setLightningArmed(_ armed: Bool, threshold: Double) {
        stateLock.lock()
        self.lightningArmed = armed
        self.lightningThreshold = threshold
        if !armed {
            self.lightningDetector.reset()
        }
        stateLock.unlock()
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let now = CFAbsoluteTimeGetCurrent()

        stateLock.lock()
        let activeConfig = config
        let center = loupeCenter
        let isArmed = lightningArmed
        let threshold = lightningThreshold
        let needsAids = activeConfig.showHistogram
            || activeConfig.focusPeakingEnabled
            || activeConfig.zebrasEnabled
            || activeConfig.focusLoupeEnabled
        let runAids = needsAids && !isBusy && (now - lastAnalyzedTime) >= 0.085
        if runAids {
            isBusy = true
            lastAnalyzedTime = now
        }
        stateLock.unlock()

        // Fast continuous frame-differencing when Lightning Auto-Trigger is armed (~30 Hz)
        if isArmed {
            let grid = TransientEventDetector.sampleLumaGrid(from: pixelBuffer, gridWidth: 24, gridHeight: 24)
            stateLock.lock()
            let reading = lightningDetector.evaluateLightning(
                lumaGrid: grid,
                globalDeltaThreshold: threshold,
                localSpikeThreshold: Float(max(0.18, threshold * 3.0)),
                minSpikeCells: 4
            )
            let canFire = reading.triggered && (now - lastLightningFireTime) >= 1.2
            if canFire {
                lastLightningFireTime = now
            }
            stateLock.unlock()

            let publishedReading = TransientDetectionReading(
                meanLuma: reading.meanLuma,
                deltaLuma: reading.deltaLuma,
                peakSpikePixels: reading.peakSpikePixels,
                triggered: canFire
            )
            onLightningEvent(publishedReading)
        }

        if runAids {
            defer {
                stateLock.lock()
                isBusy = false
                stateLock.unlock()
            }
            let snapshot = processor.analyze(
                pixelBuffer: pixelBuffer,
                config: activeConfig,
                loupeCenterNormalized: center
            )
            onSnapshot(snapshot)
        }
    }
}

// MARK: - Serialized AVFoundation Controller

private final class CaptureSessionController: @unchecked Sendable {
    let session = AVCaptureSession()

    private let sessionQueue = DispatchQueue(
        label: "com.nocturne.camera.session",
        qos: .userInitiated
    )
    private let videoAnalysisQueue = DispatchQueue(
        label: "com.nocturne.camera.videoAnalysis",
        qos: .utility
    )
    private let delegateLock = NSLock()
    private var inFlightDelegates: [Int64: PhotoCaptureDelegateBridge] = [:]
    private let videoBridge: VideoFrameAnalysisBridge

    private var isConfigured = false
    private var currentDevice: AVCaptureDevice?
    private var photoOutput: AVCapturePhotoOutput?
    private var videoDataOutput: AVCaptureVideoDataOutput?
    private var discoveredDevices: [String: AVCaptureDevice] = [:]
    private var activeDescriptor: CameraLensDescriptor?

    init(
        onAnalysisSnapshot: @escaping @Sendable (ViewfinderAnalysisSnapshot) -> Void,
        onLightningEvent: @escaping @Sendable (TransientDetectionReading) -> Void
    ) {
        self.videoBridge = VideoFrameAnalysisBridge(
            onSnapshot: onAnalysisSnapshot,
            onLightningEvent: onLightningEvent
        )
    }

    func updateAidsConfig(_ config: ViewfinderAidsConfig, loupeCenter: CGPoint) {
        videoBridge.update(config: config, loupeCenter: loupeCenter)
    }

    func setLightningArmed(_ armed: Bool, threshold: Double) {
        videoBridge.setLightningArmed(armed, threshold: threshold)
    }

    func updateVideoRotationAngle(_ angle: CGFloat) {
        sessionQueue.async { [weak self] in
            guard let connection = self?.videoDataOutput?.connection(with: .video),
                  connection.isVideoRotationAngleSupported(angle) else { return }
            connection.videoRotationAngle = angle
        }
    }

    struct SessionSetupResult: Sendable {
        let activeLens: CameraLensDescriptor
        let availableLenses: [CameraLensDescriptor]
    }

    func configureAndStart(preferredLensID: String? = nil) async throws -> SessionSetupResult {
        try await withCheckedThrowingContinuation { continuation in
            sessionQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(throwing: CameraEngineError.controllerDeallocated)
                    return
                }
                do {
                    let result = try self.configureOnQueue(preferredLensID: preferredLensID)
                    if !self.session.isRunning {
                        self.session.startRunning()
                    }
                    continuation.resume(returning: result)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func switchLens(id: String, controls: ManualControlState) async throws -> CameraLensDescriptor {
        try await withCheckedThrowingContinuation { continuation in
            sessionQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(throwing: CameraEngineError.controllerDeallocated)
                    return
                }
                do {
                    let result = try self.configureOnQueue(preferredLensID: id)
                    self.applyControlsOnQueue(controls)
                    if !self.session.isRunning {
                        self.session.startRunning()
                    }
                    continuation.resume(returning: result.activeLens)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func applyControls(_ controls: ManualControlState) async {
        await withCheckedContinuation { continuation in
            sessionQueue.async { [weak self] in
                self?.applyControlsOnQueue(controls)
                continuation.resume()
            }
        }
    }

    func focusAndExpose(at devicePoint: CGPoint, lock: Bool) async {
        await withCheckedContinuation { continuation in
            sessionQueue.async { [weak self] in
                self?.focusAndExposeOnQueue(at: devicePoint, lock: lock)
                continuation.resume()
            }
        }
    }

    func readTelemetry() async -> LiveCameraTelemetry? {
        await withCheckedContinuation { continuation in
            sessionQueue.async { [weak self] in
                guard let self, let device = self.currentDevice else {
                    continuation.resume(returning: nil)
                    return
                }
                let gains = device.deviceWhiteBalanceGains
                let clamped = WhiteBalanceMath.clampedGains(
                    red: gains.redGain,
                    green: gains.greenGain,
                    blue: gains.blueGain,
                    maxGain: device.maxWhiteBalanceGain
                )
                let avGains = AVCaptureDevice.WhiteBalanceGains(
                    redGain: clamped.red,
                    greenGain: clamped.green,
                    blueGain: clamped.blue
                )
                let tempAndTint = device.temperatureAndTintValues(for: avGains)
                let telemetry = LiveCameraTelemetry(
                    iso: device.iso,
                    shutterSeconds: CMTimeGetSeconds(device.exposureDuration),
                    lensPosition: device.lensPosition,
                    whiteBalanceKelvin: WhiteBalanceMath.clampKelvin(tempAndTint.temperature),
                    whiteBalanceTint: WhiteBalanceMath.clampTint(tempAndTint.tint),
                    exposureTargetOffset: device.exposureTargetOffset
                )
                continuation.resume(returning: telemetry)
            }
        }
    }

    func capturePhoto(
        format: CaptureOutputFormat,
        location: GeoCoordinateSnapshot?,
        rotationAngle: CGFloat
    ) async throws -> CapturedPhotoPayload {
        try await withCheckedThrowingContinuation { continuation in
            sessionQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(throwing: CameraEngineError.controllerDeallocated)
                    return
                }
                guard let photoOutput = self.photoOutput, let device = self.currentDevice else {
                    continuation.resume(throwing: CameraEngineError.noCameraAvailable)
                    return
                }

                do {
                    let settings = try self.makePhotoSettings(for: format, photoOutput: photoOutput, device: device)
                    if let connection = photoOutput.connection(with: .video),
                       connection.isVideoRotationAngleSupported(rotationAngle) {
                        connection.videoRotationAngle = rotationAngle
                    }

                    let uniqueID = settings.uniqueID
                    let bridge = PhotoCaptureDelegateBridge(
                        location: location,
                        lensName: device.localizedName,
                        iso: device.iso,
                        shutterSeconds: CMTimeGetSeconds(device.exposureDuration)
                    ) { [weak self] result in
                        self?.removeDelegate(for: uniqueID)
                        continuation.resume(with: result)
                    }

                    self.storeDelegate(bridge, for: uniqueID)
                    photoOutput.capturePhoto(with: settings, delegate: bridge)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func resumeIfConfigured() async -> Bool {
        await withCheckedContinuation { continuation in
            sessionQueue.async { [weak self] in
                guard let self, self.isConfigured else {
                    continuation.resume(returning: false)
                    return
                }
                if !self.session.isRunning {
                    self.session.startRunning()
                }
                continuation.resume(returning: self.session.isRunning)
            }
        }
    }

    func stop() async {
        await withCheckedContinuation { continuation in
            sessionQueue.async { [weak self] in
                if let self, self.session.isRunning {
                    self.session.stopRunning()
                }
                continuation.resume()
            }
        }
    }

    // MARK: - Private Queue Operations

    private func storeDelegate(_ delegate: PhotoCaptureDelegateBridge, for id: Int64) {
        delegateLock.lock()
        inFlightDelegates[id] = delegate
        delegateLock.unlock()
    }

    private func removeDelegate(for id: Int64) {
        delegateLock.lock()
        inFlightDelegates.removeValue(forKey: id)
        delegateLock.unlock()
    }

    private func discoverBackDevicesOnQueue() -> [AVCaptureDevice] {
        let physicalTypes: [AVCaptureDevice.DeviceType] = [
            .builtInUltraWideCamera,
            .builtInWideAngleCamera,
            .builtInTelephotoCamera
        ]
        let virtualTypes: [AVCaptureDevice.DeviceType] = [
            .builtInTripleCamera,
            .builtInDualWideCamera,
            .builtInDualCamera
        ]

        let physicalSession = AVCaptureDevice.DiscoverySession(
            deviceTypes: physicalTypes,
            mediaType: .video,
            position: .back
        )
        let virtualSession = AVCaptureDevice.DiscoverySession(
            deviceTypes: virtualTypes,
            mediaType: .video,
            position: .back
        )

        var ordered: [AVCaptureDevice] = []
        // Order: ultra-wide, wide, telephoto, then the best single virtual multi-cam (if any)
        for kind in physicalTypes {
            if let match = physicalSession.devices.first(where: { $0.deviceType == kind }) {
                ordered.append(match)
            }
        }
        if let bestVirtual = virtualSession.devices.first {
            ordered.append(bestVirtual)
        }
        if ordered.isEmpty, let fallback = AVCaptureDevice.default(for: .video) {
            ordered.append(fallback)
        }

        discoveredDevices = Dictionary(uniqueKeysWithValues: ordered.map { ($0.uniqueID, $0) })
        return ordered
    }

    private func configureOnQueue(preferredLensID: String?) throws -> SessionSetupResult {
        let devices = discoverBackDevicesOnQueue()
        guard !devices.isEmpty else {
            throw CameraEngineError.noCameraAvailable
        }

        let targetDevice: AVCaptureDevice
        if let preferredLensID, let matched = discoveredDevices[preferredLensID] {
            targetDevice = matched
        } else if let wide = devices.first(where: { $0.deviceType == .builtInWideAngleCamera }) {
            targetDevice = wide
        } else {
            targetDevice = devices[0]
        }

        let input: AVCaptureDeviceInput
        do {
            input = try AVCaptureDeviceInput(device: targetDevice)
        } catch {
            throw CameraEngineError.inputCreationFailed(error.localizedDescription)
        }

        session.beginConfiguration()
        defer { session.commitConfiguration() }

        session.sessionPreset = .photo

        for existingInput in session.inputs {
            session.removeInput(existingInput)
        }
        for existingOutput in session.outputs {
            session.removeOutput(existingOutput)
        }

        guard session.canAddInput(input) else {
            throw CameraEngineError.cannotAddVideoInput
        }
        session.addInput(input)

        let output = AVCapturePhotoOutput()
        guard session.canAddOutput(output) else {
            throw CameraEngineError.cannotAddPhotoOutput
        }
        session.addOutput(output)

        // Enable highest resolution (e.g., 48 MP on supported iPhones) and Apple ProRAW when supported.
        let bestDims = Self.bestPhotoDimensions(for: targetDevice)
        if bestDims.width > 0 && bestDims.height > 0 {
            output.maxPhotoDimensions = bestDims
        }
        if output.isAppleProRAWSupported {
            output.isAppleProRAWEnabled = true
        }
        output.maxPhotoQualityPrioritization = .quality

        let videoOutput = AVCaptureVideoDataOutput()
        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(videoBridge, queue: videoAnalysisQueue)
        if session.canAddOutput(videoOutput) {
            session.addOutput(videoOutput)
            if let videoConn = videoOutput.connection(with: .video),
               videoConn.isVideoRotationAngleSupported(90) {
                videoConn.videoRotationAngle = 90
            }
            self.videoDataOutput = videoOutput
        } else {
            self.videoDataOutput = nil
        }

        self.currentDevice = targetDevice
        self.photoOutput = output
        self.isConfigured = true

        let activeDesc = Self.makeDescriptor(
            for: targetDevice,
            photoOutput: output,
            isActiveDevice: true
        )
        self.activeDescriptor = activeDesc

        let allDescriptors = devices.map { dev in
            if dev.uniqueID == targetDevice.uniqueID {
                return activeDesc
            }
            return Self.makeDescriptor(for: dev, photoOutput: nil, isActiveDevice: false)
        }

        return SessionSetupResult(activeLens: activeDesc, availableLenses: allDescriptors)
    }

    private func applyControlsOnQueue(_ controls: ManualControlState) {
        guard let device = currentDevice else { return }
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }

            // 1. Exposure (ISO + Shutter + Bias)
            if controls.isoMode == .manual || controls.shutterMode == .manual {
                let format = device.activeFormat
                let targetISO: Float = if controls.isoMode == .manual {
                    max(format.minISO, min(format.maxISO, controls.manualISO))
                } else {
                    AVCaptureDevice.currentISO
                }

                let targetDuration: CMTime
                if controls.shutterMode == .manual {
                    let minS = CMTimeGetSeconds(format.minExposureDuration)
                    let maxS = CMTimeGetSeconds(format.maxExposureDuration)
                    let clampedS = max(minS, min(maxS, controls.manualShutterSeconds))
                    targetDuration = CMTimeMakeWithSeconds(clampedS, preferredTimescale: 1_000_000_000)
                } else {
                    targetDuration = AVCaptureDevice.currentExposureDuration
                }

                if device.isExposureModeSupported(.custom) {
                    device.setExposureModeCustom(duration: targetDuration, iso: targetISO)
                }
            } else {
                if !controls.isAEAFLocked && device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposureMode = .continuousAutoExposure
                }
                let clampedBias = max(
                    device.minExposureTargetBias,
                    min(device.maxExposureTargetBias, controls.exposureBiasEV)
                )
                device.setExposureTargetBias(clampedBias)
            }

            // 2. Focus (Auto / Manual / Infinity lock)
            switch controls.focusMode {
            case .auto:
                if !controls.isAEAFLocked && device.isFocusModeSupported(.continuousAutoFocus) {
                    device.focusMode = .continuousAutoFocus
                }
            case .manual:
                if device.isLockingFocusWithCustomLensPositionSupported {
                    let clampedPos = max(0.0, min(1.0, controls.manualLensPosition))
                    device.setFocusModeLocked(lensPosition: clampedPos)
                }
            case .infinityLock:
                if device.isLockingFocusWithCustomLensPositionSupported {
                    device.setFocusModeLocked(lensPosition: 1.0)
                }
            }

            // 3. White Balance (Auto / Manual Kelvin + Tint clamped to device gains)
            if controls.whiteBalanceMode == .manual {
                if device.isWhiteBalanceModeSupported(.locked) {
                    let tempTint = AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(
                        temperature: WhiteBalanceMath.clampKelvin(controls.whiteBalanceKelvin),
                        tint: WhiteBalanceMath.clampTint(controls.whiteBalanceTint)
                    )
                    let rawGains = device.deviceWhiteBalanceGains(for: tempTint)
                    let safe = WhiteBalanceMath.clampedGains(
                        red: rawGains.redGain,
                        green: rawGains.greenGain,
                        blue: rawGains.blueGain,
                        maxGain: device.maxWhiteBalanceGain
                    )
                    let finalGains = AVCaptureDevice.WhiteBalanceGains(
                        redGain: safe.red,
                        greenGain: safe.green,
                        blueGain: safe.blue
                    )
                    device.setWhiteBalanceModeLocked(with: finalGains)
                }
            } else if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                device.whiteBalanceMode = .continuousAutoWhiteBalance
            }
        } catch {
            // Device lock failed transiently; ignore and retry on next control tick.
        }
    }

    private func focusAndExposeOnQueue(at devicePoint: CGPoint, lock: Bool) {
        guard let device = currentDevice else { return }
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }

            if device.isFocusPointOfInterestSupported {
                device.focusPointOfInterest = devicePoint
                if lock && device.isFocusModeSupported(.autoFocus) {
                    device.focusMode = .autoFocus
                } else if device.isFocusModeSupported(.continuousAutoFocus) {
                    device.focusMode = .continuousAutoFocus
                }
            }

            if device.isExposurePointOfInterestSupported {
                device.exposurePointOfInterest = devicePoint
                if lock && device.isExposureModeSupported(.autoExpose) {
                    device.exposureMode = .autoExpose
                } else if device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposureMode = .continuousAutoExposure
                }
            }
        } catch {
            // Transient lock failure.
        }
    }

    private func makePhotoSettings(
        for format: CaptureOutputFormat,
        photoOutput: AVCapturePhotoOutput,
        device: AVCaptureDevice
    ) throws -> AVCapturePhotoSettings {
        let hevcAvailable = photoOutput.availablePhotoCodecTypes.contains(.hevc)
        let processedHEIF: [String: Any] = [AVVideoCodecKey: hevcAvailable ? AVVideoCodecType.hevc : AVVideoCodecType.jpeg]
        let processedJPEG: [String: Any] = [AVVideoCodecKey: AVVideoCodecType.jpeg]

        let rawFormats = photoOutput.availableRawPhotoPixelFormatTypes
        let proRAWFormat = rawFormats.first { AVCapturePhotoOutput.isAppleProRAWPixelFormat($0) }
        let bayerRAWFormat = rawFormats.first { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }

        let settings: AVCapturePhotoSettings
        var useMaxDimensions = true

        switch format {
        case .heif:
            settings = AVCapturePhotoSettings(format: processedHEIF)
        case .jpeg:
            settings = AVCapturePhotoSettings(format: processedJPEG)
        case .bayerRAW:
            guard let bayer = bayerRAWFormat else {
                throw CameraEngineError.formatUnavailable("Bayer RAW is not supported on this lens.")
            }
            settings = AVCapturePhotoSettings(rawPixelFormatType: bayer)
            // Bayer RAW uses sensor native Bayer dimensions; avoid overriding with 48MP processed dimensions.
            useMaxDimensions = false
        case .appleProRAW:
            guard photoOutput.isAppleProRAWEnabled, let proRAW = proRAWFormat else {
                throw CameraEngineError.formatUnavailable("Apple ProRAW is not supported on this device or lens.")
            }
            settings = AVCapturePhotoSettings(rawPixelFormatType: proRAW)
        case .rawPlusHEIF:
            if photoOutput.isAppleProRAWEnabled, let proRAW = proRAWFormat {
                settings = AVCapturePhotoSettings(
                    rawPixelFormatType: proRAW,
                    processedFormat: processedHEIF
                )
            } else if let bayer = bayerRAWFormat {
                settings = AVCapturePhotoSettings(
                    rawPixelFormatType: bayer,
                    processedFormat: processedHEIF
                )
                useMaxDimensions = false
            } else {
                settings = AVCapturePhotoSettings(format: processedHEIF)
            }
        }

        if useMaxDimensions {
            let bestDims = Self.bestPhotoDimensions(for: device)
            if bestDims.width > 0 && bestDims.height > 0 {
                settings.maxPhotoDimensions = bestDims
            }
        }

        settings.photoQualityPrioritization = .quality
        return settings
    }

    private static func bestPhotoDimensions(for device: AVCaptureDevice) -> CMVideoDimensions {
        device.activeFormat.supportedMaxPhotoDimensions.max { lhs, rhs in
            Int64(lhs.width) * Int64(lhs.height) < Int64(rhs.width) * Int64(rhs.height)
        } ?? CMVideoDimensions(width: 0, height: 0)
    }

    private static func makeDescriptor(
        for device: AVCaptureDevice,
        photoOutput: AVCapturePhotoOutput?,
        isActiveDevice: Bool
    ) -> CameraLensDescriptor {
        let format = device.activeFormat
        let bestDims = bestPhotoDimensions(for: device)
        let kind: CameraDeviceKind
        let shortLabel: String
        let isVirtual: Bool

        switch device.deviceType {
        case .builtInUltraWideCamera:
            kind = .ultraWide
            shortLabel = "0.5×"
            isVirtual = false
        case .builtInWideAngleCamera:
            kind = .wide
            shortLabel = "1×"
            isVirtual = false
        case .builtInTelephotoCamera:
            kind = .telephoto
            shortLabel = "TELE"
            isVirtual = false
        case .builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera:
            kind = .virtualMultiCam
            shortLabel = "AUTO"
            isVirtual = true
        default:
            kind = .wide
            shortLabel = "1×"
            isVirtual = device.isVirtualDevice
        }

        let supportsBayer: Bool
        let supportsProRAW: Bool
        if isActiveDevice, let photoOutput {
            let rawTypes = photoOutput.availableRawPhotoPixelFormatTypes
            supportsBayer = rawTypes.contains { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }
            supportsProRAW = photoOutput.isAppleProRAWSupported
                && rawTypes.contains { AVCapturePhotoOutput.isAppleProRAWPixelFormat($0) }
        } else {
            supportsBayer = !isVirtual
            supportsProRAW = false
        }

        return CameraLensDescriptor(
            id: device.uniqueID,
            localizedName: device.localizedName,
            shortLabel: shortLabel,
            deviceKind: kind,
            isVirtual: isVirtual,
            minISO: format.minISO,
            maxISO: format.maxISO,
            minExposureSeconds: CMTimeGetSeconds(format.minExposureDuration),
            maxExposureSeconds: CMTimeGetSeconds(format.maxExposureDuration),
            minExposureBias: device.minExposureTargetBias,
            maxExposureBias: device.maxExposureTargetBias,
            maxWhiteBalanceGain: device.maxWhiteBalanceGain,
            maxPhotoWidth: bestDims.width,
            maxPhotoHeight: bestDims.height,
            supportsBayerRAW: supportsBayer,
            supportsProRAW: supportsProRAW
        )
    }
}

// MARK: - Main-Actor Observable CameraEngine

@Observable
@MainActor
final class CameraEngine {
    private(set) var authorizationState: CameraAuthorizationState
    private(set) var sessionState: CameraSessionState = .idle
    private(set) var availableLenses: [CameraLensDescriptor] = []
    private(set) var activeLens: CameraLensDescriptor?

    private(set) var controls = ManualControlState()
    private(set) var telemetry = LiveCameraTelemetry()
    var selectedFormat: CaptureOutputFormat = .heif
    var selfTimer: SelfTimerOption = .off
    var intervalometer = IntervalometerSettings()
    var locationTaggingEnabled: Bool = true
    var shutterSoundEnabled: Bool = false
    var stackingQualityPreference: StackingQualityPreference = .balanced
    var alwaysExport16BitTIFF: Bool = false

    struct CaptureLogEvent: Sendable {
        let presetName: String
        let modeLabel: String
        let lensName: String
        let iso: Float
        let shutterSeconds: Double
        let framesCaptured: Int
        let framesAccepted: Int
        let framesRejectedLucky: Int
        let formatLabel: String
        let exported16BitTIFF: Bool
        let exportedTimelapse: Bool
        let photoAssetID: String?
    }
    var onCaptureLogged: (@MainActor (CaptureLogEvent, UIImage?) -> Void)?
    var activePresetName: String = PresetCatalog.standardPro.name

    private(set) var isCapturing: Bool = false
    private(set) var countdownRemaining: Int?
    private(set) var isIntervalometerRunning: Bool = false
    private(set) var intervalometerShotCount: Int = 0
    private(set) var lastThumbnail: UIImage?
    private(set) var captureToastMessage: String?
    private(set) var focusReticlePoint: CGPoint?
    private(set) var isFocusReticleLocked: Bool = false

    var aidsConfig = ViewfinderAidsConfig() {
        didSet {
            syncAidsToController()
            if !aidsConfig.focusPeakingEnabled && !aidsConfig.zebrasEnabled {
                aidsOverlayImage = nil
            }
            if !aidsConfig.focusLoupeEnabled {
                focusLoupeImage = nil
            }
        }
    }
    var loupeCenterNormalized: CGPoint = CGPoint(x: 0.5, y: 0.5) {
        didSet {
            syncAidsToController()
        }
    }
    private(set) var liveHistogram: HistogramSnapshot = .empty
    private(set) var aidsOverlayImage: CGImage?
    private(set) var focusLoupeImage: CGImage?

    var stackingConfig = StackingJobConfig(mode: .singleFrame, targetFrames: 1, alignment: .none)
    private(set) var stackingProgress = StackingProgressState()
    var exportStarTrailsTimelapse: Bool = false
    var activeSpecialBehavior: SpecialCaptureBehavior = .none

    // Lightning auto-trigger state
    private(set) var isLightningArmed: Bool = false
    private(set) var lightningTriggerCount: Int = 0
    private(set) var lightningDeltaLevel: Double = 0
    var lightningThreshold: Double = 0.08 {
        didSet {
            if isLightningArmed {
                controller?.setLightningArmed(true, threshold: lightningThreshold)
            }
        }
    }
    var latestRotationAngle: CGFloat = 90
    var latestLocationForAutoTriggers: GeoCoordinateSnapshot?

    let volumeShutterMonitor = VolumeShutterMonitor()

    private var controller: CaptureSessionController!
    private let photoSaver = PhotoLibrarySaver()
    private let notificationBag = NotificationBag()
    private var telemetryTask: Task<Void, Never>?
    private var scheduledCaptureTask: Task<Void, Never>?
    private var stackingTask: Task<Void, Never>?
    private var darkFrameContinuation: CheckedContinuation<Bool, Never>?
    private var stopStackEarlyRequested = false
    private var reticleHideTask: Task<Void, Never>?
    private var toastHideTask: Task<Void, Never>?

    var previewSession: AVCaptureSession {
        controller.session
    }

    init() {
        self.authorizationState = CameraAuthorizationState(
            avStatus: AVCaptureDevice.authorizationStatus(for: .video)
        )
        self.controller = CaptureSessionController(
            onAnalysisSnapshot: { [weak self] snapshot in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let hist = snapshot.histogram {
                        self.liveHistogram = hist
                    }
                    if self.aidsConfig.focusPeakingEnabled || self.aidsConfig.zebrasEnabled {
                        self.aidsOverlayImage = snapshot.aidsOverlayImage
                    } else {
                        self.aidsOverlayImage = nil
                    }
                    if self.aidsConfig.focusLoupeEnabled {
                        self.focusLoupeImage = snapshot.focusLoupeImage
                    } else {
                        self.focusLoupeImage = nil
                    }
                }
            },
            onLightningEvent: { [weak self] reading in
                Task { @MainActor [weak self] in
                    guard let self, self.isLightningArmed else { return }
                    self.lightningDeltaLevel = reading.deltaLuma
                    if reading.triggered && !self.isCapturing {
                        self.lightningTriggerCount += 1
                        HapticsEngine.shared.shutterPress()
                        await self.performSingleCapture(
                            location: self.latestLocationForAutoTriggers,
                            rotationAngle: self.latestRotationAngle
                        )
                    }
                }
            }
        )
        syncAidsToController()
        registerSessionObservers()
    }

    func updateVideoRotationAngle(_ angle: CGFloat) {
        controller.updateVideoRotationAngle(angle)
    }

    private func syncAidsToController() {
        controller?.updateAidsConfig(aidsConfig, loupeCenter: loupeCenterNormalized)
    }

    // MARK: - Lifecycle

    func start() async {
        #if targetEnvironment(simulator)
        sessionState = .simulatorUnavailable
        return
        #else
        refreshAuthorizationState()

        if authorizationState == .notDetermined {
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            authorizationState = granted ? .authorized : .denied
        }

        guard authorizationState == .authorized else {
            sessionState = .idle
            return
        }

        if sessionState == .running {
            return
        }

        sessionState = .configuring
        do {
            let result = try await controller.configureAndStart()
            availableLenses = result.availableLenses
            activeLens = result.activeLens
            syncManualBoundsToActiveLens()
            sanitizeFormatForActiveLens()
            sessionState = .running
            startTelemetryLoop()
            volumeShutterMonitor.start()
        } catch {
            sessionState = .failed(error.localizedDescription)
        }
        #endif
    }

    func handleSceneDidBecomeActive() async {
        #if targetEnvironment(simulator)
        sessionState = .simulatorUnavailable
        return
        #else
        refreshAuthorizationState()
        guard authorizationState == .authorized else { return }

        if await controller.resumeIfConfigured() {
            sessionState = .running
            startTelemetryLoop()
            volumeShutterMonitor.start()
        } else {
            await start()
        }
        #endif
    }

    func handleSceneDidEnterBackground() async {
        disarmLightning()
        cancelScheduledCapture()
        cancelStacking()
        stopTelemetryLoop()
        volumeShutterMonitor.stop()
        #if targetEnvironment(simulator)
        return
        #else
        await controller.stop()
        if sessionState == .running {
            sessionState = .idle
        }
        #endif
    }

    func refreshAuthorizationState() {
        authorizationState = CameraAuthorizationState(
            avStatus: AVCaptureDevice.authorizationStatus(for: .video)
        )
    }

    // MARK: - Lens Switching

    func selectLens(_ lens: CameraLensDescriptor) async {
        guard lens.id != activeLens?.id else { return }
        HapticsEngine.shared.buttonTap()

        // Switching onto a virtual multi-cam lens returns exposure & focus to auto.
        if lens.isVirtual && controls.requiresPhysicalLens {
            controls.isoMode = .auto
            controls.shutterMode = .auto
            controls.focusMode = .auto
        }

        do {
            let updated = try await controller.switchLens(id: lens.id, controls: controls)
            activeLens = updated
            if let idx = availableLenses.firstIndex(where: { $0.id == updated.id }) {
                availableLenses[idx] = updated
            }
            syncManualBoundsToActiveLens()
            sanitizeFormatForActiveLens()
        } catch {
            showToast(error.localizedDescription)
        }
    }

    private func ensurePhysicalLensIfNeeded() async {
        guard let current = activeLens, current.isVirtual else { return }
        if let widePhysical = availableLenses.first(where: { !$0.isVirtual && $0.deviceKind == .wide })
            ?? availableLenses.first(where: { !$0.isVirtual }) {
            do {
                let updated = try await controller.switchLens(id: widePhysical.id, controls: controls)
                activeLens = updated
                syncManualBoundsToActiveLens()
                sanitizeFormatForActiveLens()
                showToast("Switched to physical \(updated.shortLabel) lens for manual control")
            } catch {
                showToast(error.localizedDescription)
            }
        }
    }

    // MARK: - Manual Controls

    func setISOMode(_ mode: ParameterMode) {
        controls.isoMode = mode
        if mode == .manual {
            controls.manualISO = telemetry.iso
            controls.isAEAFLocked = false
        }
        pushControlsToHardware()
    }

    func setManualISO(_ iso: Float) {
        controls.isoMode = .manual
        controls.manualISO = iso
        controls.isAEAFLocked = false
        pushControlsToHardware()
    }

    func setShutterMode(_ mode: ParameterMode) {
        controls.shutterMode = mode
        if mode == .manual {
            controls.manualShutterSeconds = telemetry.shutterSeconds
            controls.isAEAFLocked = false
        }
        pushControlsToHardware()
    }

    func setManualShutter(_ seconds: Double) {
        controls.shutterMode = .manual
        controls.manualShutterSeconds = seconds
        controls.isAEAFLocked = false
        pushControlsToHardware()
    }

    func setFocusMode(_ mode: FocusControlMode) {
        controls.focusMode = mode
        if mode == .manual {
            controls.manualLensPosition = telemetry.lensPosition
        } else if mode == .infinityLock {
            controls.manualLensPosition = 1.0
            HapticsEngine.shared.buttonTap()
        }
        controls.isAEAFLocked = false
        pushControlsToHardware()
    }

    func setManualFocus(_ position: Float) {
        controls.focusMode = .manual
        controls.manualLensPosition = max(0, min(1, position))
        controls.isAEAFLocked = false
        pushControlsToHardware()
    }

    func toggleInfinityLock() {
        if controls.focusMode == .infinityLock {
            setFocusMode(.auto)
        } else {
            setFocusMode(.infinityLock)
        }
    }

    func setWhiteBalanceMode(_ mode: ParameterMode) {
        controls.whiteBalanceMode = mode
        if mode == .manual {
            controls.whiteBalanceKelvin = telemetry.whiteBalanceKelvin
            controls.whiteBalanceTint = telemetry.whiteBalanceTint
        }
        pushControlsToHardware()
    }

    func setWhiteBalance(kelvin: Float? = nil, tint: Float? = nil) {
        controls.whiteBalanceMode = .manual
        if let kelvin {
            controls.whiteBalanceKelvin = WhiteBalanceMath.clampKelvin(kelvin)
        }
        if let tint {
            controls.whiteBalanceTint = WhiteBalanceMath.clampTint(tint)
        }
        pushControlsToHardware()
    }

    func setExposureBias(_ ev: Float) {
        controls.isoMode = .auto
        controls.shutterMode = .auto
        controls.exposureBiasEV = ev
        pushControlsToHardware()
    }

    func resetAllToAuto() {
        controls = ManualControlState()
        isFocusReticleLocked = false
        focusReticlePoint = nil
        HapticsEngine.shared.buttonTap()
        pushControlsToHardware()
    }

    func handleTapToFocus(devicePoint: CGPoint, viewPoint: CGPoint, lockAEAF: Bool) {
        controls.isAEAFLocked = lockAEAF
        if lockAEAF {
            controls.focusMode = .auto
            controls.isoMode = .auto
            controls.shutterMode = .auto
            HapticsEngine.shared.buttonTap()
        }
        focusReticlePoint = viewPoint
        isFocusReticleLocked = lockAEAF
        loupeCenterNormalized = CGPoint(
            x: max(0.15, min(0.85, devicePoint.y)),
            y: max(0.15, min(0.85, devicePoint.x))
        )

        reticleHideTask?.cancel()
        if !lockAEAF {
            reticleHideTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1.8))
                guard !Task.isCancelled else { return }
                self?.focusReticlePoint = nil
            }
        }

        Task {
            await controller.focusAndExpose(at: devicePoint, lock: lockAEAF)
        }
    }

    func unlockAEAF() {
        controls.isAEAFLocked = false
        isFocusReticleLocked = false
        focusReticlePoint = nil
        pushControlsToHardware()
    }

    private func pushControlsToHardware() {
        let snapshot = controls
        Task { [weak self] in
            guard let self else { return }
            if snapshot.requiresPhysicalLens {
                await self.ensurePhysicalLensIfNeeded()
            }
            await self.controller.applyControls(self.controls)
        }
    }

    // MARK: - Preset Application & Lightning Auto-Trigger

    func applyPreset(
        _ preset: CapturePreset,
        ndStops: SimulatedNDStops = .nd16,
        cometTrailsOverride: Bool? = nil,
        quality: StackingQualityPreference? = nil
    ) async {
        disarmLightning()
        activePresetName = preset.name
        activeSpecialBehavior = preset.specialBehavior
        exportStarTrailsTimelapse = preset.stacking.exportTimelapseVideo

        // 1. Switch to the preset's preferred physical lens when available
        if let targetLens = resolvePreferredLens(preset.lensPreference), targetLens.id != activeLens?.id {
            await selectLens(targetLens)
        }

        // 2. Apply exposure, focus, and white balance settings
        if preset.exposure.isoMode == "manual", let targetISO = preset.exposure.targetISO {
            controls.isoMode = .manual
            controls.manualISO = targetISO
        } else {
            controls.isoMode = .auto
        }

        if preset.exposure.shutterMode == "manual" {
            controls.shutterMode = .manual
            if preset.exposure.preferMaxHardwareShutter, let maxS = activeLens?.maxExposureSeconds {
                controls.manualShutterSeconds = maxS
            } else if let targetS = preset.exposure.targetShutterSeconds {
                controls.manualShutterSeconds = targetS
            }
        } else {
            controls.shutterMode = .auto
        }

        controls.exposureBiasEV = preset.exposure.exposureBiasEV

        if let kelvin = preset.exposure.whiteBalanceKelvin {
            controls.whiteBalanceMode = .manual
            controls.whiteBalanceKelvin = WhiteBalanceMath.clampKelvin(Float(kelvin))
            controls.whiteBalanceTint = WhiteBalanceMath.clampTint(preset.exposure.whiteBalanceTint)
        } else {
            controls.whiteBalanceMode = .auto
        }

        switch preset.focus {
        case .auto:
            controls.focusMode = .auto
        case .infinityLock:
            controls.focusMode = .infinityLock
            controls.manualLensPosition = 1.0
        case .manual(let pos):
            controls.focusMode = .manual
            controls.manualLensPosition = max(0, min(1, pos))
        }

        syncManualBoundsToActiveLens()

        let requestedFormat = preset.format.outputFormat
        if let lens = activeLens, lens.availableFormats.contains(requestedFormat) {
            selectedFormat = requestedFormat
        }

        stackingConfig = preset.makeStackingJobConfig(
            quality: quality ?? stackingQualityPreference,
            ndStops: ndStops,
            cometTrailsOverride: cometTrailsOverride
        )
        if alwaysExport16BitTIFF {
            stackingConfig.export16BitTIFF = true
        }

        pushControlsToHardware()
        showToast("Preset: \(preset.name)")
    }

    func toggleLightningArmed() {
        if isLightningArmed {
            disarmLightning()
            showToast("Lightning trigger disarmed")
        } else {
            #if targetEnvironment(simulator)
            showToast("Lightning frame differencing requires physical camera hardware.")
            return
            #else
            isLightningArmed = true
            lightningTriggerCount = 0
            lightningDeltaLevel = 0
            controller.setLightningArmed(true, threshold: lightningThreshold)
            HapticsEngine.shared.buttonTap()
            showToast("Lightning trigger ARMED — watching sky")
            #endif
        }
    }

    func disarmLightning() {
        guard isLightningArmed else { return }
        isLightningArmed = false
        lightningDeltaLevel = 0
        controller?.setLightningArmed(false, threshold: lightningThreshold)
    }

    private func resolvePreferredLens(_ preference: LensPreference) -> CameraLensDescriptor? {
        let physical = availableLenses.filter { !$0.isVirtual }
        switch preference {
        case .ultraWide:
            return physical.first(where: { $0.deviceKind == .ultraWide })
                ?? physical.first(where: { $0.deviceKind == .wide })
        case .wide:
            return physical.first(where: { $0.deviceKind == .wide }) ?? physical.first
        case .maxTelephoto:
            return physical.first(where: { $0.deviceKind == .telephoto })
                ?? physical.first(where: { $0.deviceKind == .wide })
        case .userSelected:
            return nil
        }
    }

    // MARK: - Shutter, Self-Timer, Intervalometer & Computational Stacking

    func triggerShutter(
        location: GeoCoordinateSnapshot?,
        rotationAngle: CGFloat,
        thermalLevel: ThermalLevel = .nominal,
        presetName: String? = nil
    ) {
        latestRotationAngle = rotationAngle
        latestLocationForAutoTriggers = location

        if activeSpecialBehavior == .lightningAutoTrigger {
            toggleLightningArmed()
            return
        }

        if stackingProgress.isActive {
            finishStackEarly()
            return
        }

        if isIntervalometerRunning || countdownRemaining != nil {
            cancelScheduledCapture()
            return
        }

        HapticsEngine.shared.shutterPress()

        if stackingConfig.mode != .singleFrame {
            startStackingCapture(
                config: stackingConfig,
                modeTitle: presetName ?? stackingConfig.mode.displayName,
                location: location,
                rotationAngle: rotationAngle,
                thermalLevel: thermalLevel
            )
            return
        }

        if intervalometer.isEnabled {
            startIntervalometer(location: location, rotationAngle: rotationAngle)
            return
        }

        if selfTimer != .off {
            startCountdownAndCapture(
                seconds: selfTimer.rawValue,
                location: location,
                rotationAngle: rotationAngle
            )
            return
        }

        Task {
            await performSingleCapture(location: location, rotationAngle: rotationAngle)
        }
    }

    func confirmDarkFrameReady() {
        darkFrameContinuation?.resume(returning: true)
        darkFrameContinuation = nil
    }

    func skipDarkFrame() {
        darkFrameContinuation?.resume(returning: false)
        darkFrameContinuation = nil
    }

    func finishStackEarly() {
        stopStackEarlyRequested = true
    }

    func cancelStacking() {
        stopStackEarlyRequested = false
        darkFrameContinuation?.resume(returning: false)
        darkFrameContinuation = nil
        stackingTask?.cancel()
        stackingTask = nil
        stackingProgress = StackingProgressState()
    }

    func startStackingCapture(
        config: StackingJobConfig,
        modeTitle: String,
        location: GeoCoordinateSnapshot?,
        rotationAngle: CGFloat,
        thermalLevel: ThermalLevel
    ) {
        #if targetEnvironment(simulator)
        showToast("Metal burst stacking requires physical iPhone camera hardware.")
        return
        #else
        guard sessionState == .running, !stackingProgress.isActive else { return }

        var effectiveConfig = config
        effectiveConfig.quality = stackingQualityPreference
        if alwaysExport16BitTIFF {
            effectiveConfig.export16BitTIFF = true
        }
        let thermalCapped = ThermalPolicy.recommendedFrameCount(
            requested: config.targetFrames,
            thermalLevel: thermalLevel
        )
        if effectiveConfig.mode == .hdrExposureFusion {
            effectiveConfig.targetFrames = max(3, effectiveConfig.hdrBracketEVs.count)
        } else {
            effectiveConfig.targetFrames = thermalCapped
        }

        if thermalCapped < config.targetFrames && effectiveConfig.mode != .hdrExposureFusion {
            showToast("Thermal cap applied: \(thermalCapped) frames")
        }

        stopStackEarlyRequested = false
        stackingProgress = StackingProgressState(
            phase: effectiveConfig.useDarkFrame ? .waitingForDarkFrame : .stacking,
            framesCaptured: 0,
            framesAccepted: 0,
            framesRejectedLucky: 0,
            targetFrames: effectiveConfig.targetFrames,
            estimatedSecondsRemaining: Double(effectiveConfig.targetFrames) * max(0.35, telemetry.shutterSeconds),
            lastSharpnessScore: 0,
            livePreview: nil,
            activeModeName: modeTitle
        )

        stackingTask?.cancel()
        stackingTask = Task { [weak self] in
            guard let self else { return }
            await self.runStackingSession(
                config: effectiveConfig,
                location: location,
                rotationAngle: rotationAngle
            )
        }
        #endif
    }

    private func runStackingSession(
        config: StackingJobConfig,
        location: GeoCoordinateSnapshot?,
        rotationAngle: CGFloat
    ) async {
        do {
            let stacker = try StreamingMetalStacker(config: config)

            // Optional user-guided dark frame calibration
            if config.useDarkFrame {
                let captureDark = await withCheckedContinuation { continuation in
                    self.darkFrameContinuation = continuation
                }
                guard !Task.isCancelled else { return }

                if captureDark {
                    stackingProgress.phase = .capturingDarkFrame
                    let darkPayload = try await controller.capturePhoto(
                        format: .heif,
                        location: nil,
                        rotationAngle: rotationAngle
                    )
                    if let darkCG = Self.decodeCGImage(from: darkPayload) {
                        await Task.detached(priority: .userInitiated) {
                            stacker.setDarkFrame(darkCG)
                        }.value
                    }
                    showToast("Dark frame calibrated — uncover lens")
                    try? await Task.sleep(for: .seconds(1.5))
                }
            }

            guard !Task.isCancelled else { return }
            stackingProgress.phase = .stacking

            let startTime = CFAbsoluteTimeGetCurrent()
            let originalBias = controls.exposureBiasEV
            let isHDR = config.mode == .hdrExposureFusion
            let recordTimelapse = exportStarTrailsTimelapse && (config.mode == .lightenMax || config.mode == .cometTrails)
            let timelapseExporter: TimelapseVideoExporter? = recordTimelapse ? TimelapseVideoExporter() : nil
            let detectMeteors = (activeSpecialBehavior == .meteorStreakComposite)
            var meteorDetector = TransientEventDetector(gridWidth: 24, gridHeight: 24)
            var meteorFramesFound = 0

            for idx in 0..<config.targetFrames {
                if Task.isCancelled || stopStackEarlyRequested {
                    break
                }

                if isHDR && idx < config.hdrBracketEVs.count {
                    controls.isoMode = .auto
                    controls.shutterMode = .auto
                    controls.exposureBiasEV = config.hdrBracketEVs[idx]
                    await controller.applyControls(controls)
                    try? await Task.sleep(for: .milliseconds(160))
                }

                let payload = try await controller.capturePhoto(
                    format: .heif,
                    location: nil,
                    rotationAngle: rotationAngle
                )

                guard let cgImage = Self.decodeCGImage(from: payload) else { continue }

                if detectMeteors {
                    let grid = Self.sampleLumaGrid(from: cgImage, size: 24)
                    let reading = meteorDetector.evaluateMeteorStreak(lumaGrid: grid)
                    if reading.triggered {
                        meteorFramesFound += 1
                    }
                }

                let shouldPreview = recordTimelapse || idx == 0 || idx == config.targetFrames - 1 || idx.isMultiple(of: 2)

                let stepResult = await Task.detached(priority: .userInitiated) {
                    stacker.ingestFrame(cgImage, renderPreview: shouldPreview)
                }.value

                if let exporter = timelapseExporter, let preview = stepResult.preview {
                    await Task.detached(priority: .utility) {
                        exporter.append(cgImage: preview)
                    }.value
                }

                let elapsed = CFAbsoluteTimeGetCurrent() - startTime
                let avgPerFrame = elapsed / Double(idx + 1)
                let remaining = max(0, Double(config.targetFrames - (idx + 1)) * avgPerFrame)

                stackingProgress.framesCaptured = stacker.framesCaptured
                stackingProgress.framesAccepted = stacker.framesAccepted
                stackingProgress.framesRejectedLucky = stacker.framesRejectedLucky
                stackingProgress.estimatedSecondsRemaining = remaining
                stackingProgress.lastSharpnessScore = stepResult.sharpness
                if let preview = stepResult.preview {
                    stackingProgress.livePreview = preview
                }
            }

            if isHDR {
                controls.exposureBiasEV = originalBias
                await controller.applyControls(controls)
            }

            guard !Task.isCancelled else {
                timelapseExporter?.cancel()
                stackingProgress = StackingProgressState()
                return
            }

            stackingProgress.phase = .finalizing
            let output = try await Task.detached(priority: .userInitiated) {
                try stacker.finalize()
            }.value

            let previewUIImage = UIImage(cgImage: output.previewImage)
            lastThumbnail = previewUIImage
            let effectiveLoc = locationTaggingEnabled ? location : nil
            let assetID = try await photoSaver.saveStackedOutput(output, location: effectiveLoc)

            var exportedVideo = false
            if let exporter = timelapseExporter {
                exportedVideo = (await exporter.finishAndSaveToPhotos()) != nil
            }

            if shutterSoundEnabled {
                AudioServicesPlaySystemSound(1108)
            }
            HapticsEngine.shared.success()
            onCaptureLogged?(
                CaptureLogEvent(
                    presetName: activePresetName,
                    modeLabel: config.mode.displayName,
                    lensName: activeLens?.localizedName ?? "Camera",
                    iso: telemetry.iso,
                    shutterSeconds: telemetry.shutterSeconds,
                    framesCaptured: stacker.framesCaptured,
                    framesAccepted: output.framesAccepted,
                    framesRejectedLucky: output.framesRejectedLucky,
                    formatLabel: output.tiff16BitData != nil ? "HEIF + 16-bit TIFF" : "16-bit HEIF",
                    exported16BitTIFF: output.tiff16BitData != nil,
                    exportedTimelapse: exportedVideo,
                    photoAssetID: assetID
                ),
                previewUIImage
            )
            stackingProgress = StackingProgressState()
            if exportedVideo {
                showToast("Saved \(output.framesAccepted)-frame stack + MP4 timelapse")
            } else if detectMeteors {
                showToast("Saved \(output.framesAccepted)-frame meteor stack (\(meteorFramesFound) streak hits)")
            } else {
                showToast("Saved \(output.framesAccepted)-frame 16-bit stack to Photos")
            }
        } catch {
            if !Task.isCancelled {
                HapticsEngine.shared.warning()
                stackingProgress = StackingProgressState()
                showToast("Stack failed: \(error.localizedDescription)")
            }
        }
    }

    private static func decodeCGImage(from payload: CapturedPhotoPayload) -> CGImage? {
        guard let data = payload.processedData ?? payload.rawData,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private static func sampleLumaGrid(from cgImage: CGImage, size: Int) -> [Float] {
        var bytes = [UInt8](repeating: 0, count: size * size)
        let cs = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: &bytes,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: size,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return []
        }
        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: size, height: size))
        let inv255: Float = 1.0 / 255.0
        return bytes.map { Float($0) * inv255 }
    }

    func cancelScheduledCapture() {
        scheduledCaptureTask?.cancel()
        scheduledCaptureTask = nil
        countdownRemaining = nil
        isIntervalometerRunning = false
    }

    private func startCountdownAndCapture(
        seconds: Int,
        location: GeoCoordinateSnapshot?,
        rotationAngle: CGFloat
    ) {
        scheduledCaptureTask?.cancel()
        scheduledCaptureTask = Task { [weak self] in
            guard let self else { return }
            for remaining in stride(from: seconds, through: 1, by: -1) {
                guard !Task.isCancelled else { break }
                self.countdownRemaining = remaining
                HapticsEngine.shared.dialTick()
                try? await Task.sleep(for: .seconds(1))
            }
            self.countdownRemaining = nil
            guard !Task.isCancelled else { return }
            await self.performSingleCapture(location: location, rotationAngle: rotationAngle)
        }
    }

    private func startIntervalometer(location: GeoCoordinateSnapshot?, rotationAngle: CGFloat) {
        scheduledCaptureTask?.cancel()
        isIntervalometerRunning = true
        intervalometerShotCount = 0

        let interval = intervalometer.clampedInterval
        let targetTotal = intervalometer.totalShots

        scheduledCaptureTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled && self.isIntervalometerRunning {
                await self.performSingleCapture(location: location, rotationAngle: rotationAngle)
                self.intervalometerShotCount += 1

                if targetTotal > 0 && self.intervalometerShotCount >= targetTotal {
                    break
                }
                try? await Task.sleep(for: .seconds(interval))
            }
            self.isIntervalometerRunning = false
            self.showToast("Intervalometer complete (\(self.intervalometerShotCount) shots)")
        }
    }

    private func performSingleCapture(location: GeoCoordinateSnapshot?, rotationAngle: CGFloat) async {
        #if targetEnvironment(simulator)
        showToast("Capture requires physical iPhone camera hardware.")
        return
        #else
        guard sessionState == .running, !isCapturing else { return }
        isCapturing = true
        defer { isCapturing = false }

        let formatToUse = selectedFormat
        let effectiveLocation = locationTaggingEnabled ? location : nil

        do {
            let payload = try await controller.capturePhoto(
                format: formatToUse,
                location: effectiveLocation,
                rotationAngle: rotationAngle
            )
            let thumb = PhotoLibrarySaver.makeThumbnail(from: payload)
            if let thumb {
                lastThumbnail = thumb
            }
            let assetID = try await photoSaver.save(payload: payload)
            if shutterSoundEnabled {
                AudioServicesPlaySystemSound(1108)
            }
            HapticsEngine.shared.success()
            onCaptureLogged?(
                CaptureLogEvent(
                    presetName: activePresetName,
                    modeLabel: "Single Frame",
                    lensName: payload.lensName,
                    iso: payload.iso,
                    shutterSeconds: payload.shutterSeconds,
                    framesCaptured: 1,
                    framesAccepted: 1,
                    framesRejectedLucky: 0,
                    formatLabel: formatToUse.shortLabel,
                    exported16BitTIFF: false,
                    exportedTimelapse: false,
                    photoAssetID: assetID
                ),
                thumb
            )
            showToast("Saved \(formatToUse.shortLabel) to Photos")
        } catch {
            HapticsEngine.shared.warning()
            showToast(error.localizedDescription)
        }
        #endif
    }

    // MARK: - Helpers

    private func syncManualBoundsToActiveLens() {
        guard let lens = activeLens else { return }
        controls.manualISO = max(lens.minISO, min(lens.maxISO, controls.manualISO))
        controls.manualShutterSeconds = max(
            lens.minExposureSeconds,
            min(lens.maxExposureSeconds, controls.manualShutterSeconds)
        )
        controls.exposureBiasEV = max(
            lens.minExposureBias,
            min(lens.maxExposureBias, controls.exposureBiasEV)
        )
    }

    private func sanitizeFormatForActiveLens() {
        guard let lens = activeLens else { return }
        if !lens.availableFormats.contains(selectedFormat) {
            selectedFormat = .heif
        }
    }

    private func startTelemetryLoop() {
        telemetryTask?.cancel()
        telemetryTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if let sample = await self.controller.readTelemetry() {
                    self.telemetry = sample
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    private func stopTelemetryLoop() {
        telemetryTask?.cancel()
        telemetryTask = nil
    }

    private func showToast(_ message: String) {
        captureToastMessage = message
        toastHideTask?.cancel()
        toastHideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.6))
            guard !Task.isCancelled else { return }
            self?.captureToastMessage = nil
        }
    }

    private func registerSessionObservers() {
        let session = controller.session

        notificationBag.add(
            name: AVCaptureSession.wasInterruptedNotification,
            object: session,
            queue: .main
        ) { [weak self] notification in
            let rawReason = (notification.userInfo?[AVCaptureSessionInterruptionReasonKey] as? NSNumber)?.intValue
            let reason = CameraInterruptionReason(avReasonRawValue: rawReason)
            Task { @MainActor [weak self] in
                self?.sessionState = .interrupted(reason)
            }
        }

        notificationBag.add(
            name: AVCaptureSession.interruptionEndedNotification,
            object: session,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if await self.controller.resumeIfConfigured() {
                    self.sessionState = .running
                    self.startTelemetryLoop()
                }
            }
        }

        notificationBag.add(
            name: AVCaptureSession.runtimeErrorNotification,
            object: session,
            queue: .main
        ) { [weak self] notification in
            let nsError = notification.userInfo?[AVCaptureSessionErrorKey] as? NSError
            let description = nsError?.localizedDescription ?? "Unknown capture session error."
            let shouldAttemptRecovery = nsError?.code == AVError.Code.mediaServicesWereReset.rawValue
            Task { @MainActor [weak self] in
                guard let self else { return }
                if shouldAttemptRecovery {
                    let recovered = await self.controller.resumeIfConfigured()
                    self.sessionState = recovered ? .running : .failed(description)
                } else {
                    self.sessionState = .failed(description)
                }
            }
        }
    }
}
