import AVFoundation
import CoreMedia
import Foundation
import Observation

/// Serialized AVFoundation session owner keeping all blocking capture work off the main thread.
private final class CaptureSessionController: @unchecked Sendable {
    let session = AVCaptureSession()

    private let sessionQueue = DispatchQueue(
        label: "com.nocturne.camera.session",
        qos: .userInitiated
    )
    private var isConfigured = false
    private var activeDescriptor: CameraLensDescriptor?

    func configureAndStart() async throws -> CameraLensDescriptor {
        try await withCheckedThrowingContinuation { continuation in
            sessionQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(throwing: CameraEngineError.controllerDeallocated)
                    return
                }
                do {
                    let descriptor = try self.configureIfNeededOnQueue()
                    if !self.session.isRunning {
                        self.session.startRunning()
                    }
                    continuation.resume(returning: descriptor)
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

    private func configureIfNeededOnQueue() throws -> CameraLensDescriptor {
        if isConfigured, let activeDescriptor {
            return activeDescriptor
        }

        guard let device = AVCaptureDevice.default(
            .builtInWideAngleCamera,
            for: .video,
            position: .back
        ) ?? AVCaptureDevice.default(for: .video) else {
            throw CameraEngineError.noCameraAvailable
        }

        let input: AVCaptureDeviceInput
        do {
            input = try AVCaptureDeviceInput(device: device)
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

        let photoOutput = AVCapturePhotoOutput()
        guard session.canAddOutput(photoOutput) else {
            throw CameraEngineError.cannotAddPhotoOutput
        }
        session.addOutput(photoOutput)

        let format = device.activeFormat
        let descriptor = CameraLensDescriptor(
            id: device.uniqueID,
            localizedName: device.localizedName,
            shortLabel: Self.shortLabel(for: device.deviceType),
            minISO: format.minISO,
            maxISO: format.maxISO,
            minExposureSeconds: CMTimeGetSeconds(format.minExposureDuration),
            maxExposureSeconds: CMTimeGetSeconds(format.maxExposureDuration)
        )

        self.activeDescriptor = descriptor
        self.isConfigured = true
        return descriptor
    }

    private static func shortLabel(for deviceType: AVCaptureDevice.DeviceType) -> String {
        switch deviceType {
        case .builtInUltraWideCamera:
            "0.5×"
        case .builtInWideAngleCamera:
            "1×"
        case .builtInTelephotoCamera:
            "TELE"
        default:
            "CAM"
        }
    }
}

@Observable
@MainActor
final class CameraEngine {
    private(set) var authorizationState: CameraAuthorizationState
    private(set) var sessionState: CameraSessionState = .idle
    private(set) var activeLens: CameraLensDescriptor?

    private let controller = CaptureSessionController()
    private let notificationBag = NotificationBag()

    var previewSession: AVCaptureSession {
        controller.session
    }

    init() {
        self.authorizationState = CameraAuthorizationState(
            avStatus: AVCaptureDevice.authorizationStatus(for: .video)
        )
        registerSessionObservers()
    }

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
            let descriptor = try await controller.configureAndStart()
            activeLens = descriptor
            sessionState = .running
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
        } else {
            await start()
        }
        #endif
    }

    func handleSceneDidEnterBackground() async {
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

    private func registerSessionObservers() {
        let session = controller.session

        notificationBag.add(
            name: AVCaptureSession.wasInterruptedNotification,
            object: session,
            queue: .main
        ) { [weak self] notification in
            let rawReason = (notification.userInfo?[AVCaptureSession.interruptionReasonKey] as? NSNumber)?.intValue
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
                }
            }
        }

        notificationBag.add(
            name: AVCaptureSession.runtimeErrorNotification,
            object: session,
            queue: .main
        ) { [weak self] notification in
            let nsError = notification.userInfo?[AVCaptureSession.errorKey] as? NSError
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
