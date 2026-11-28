import AVFoundation
import Foundation

enum CameraAuthorizationState: String, Equatable, Sendable {
    case notDetermined
    case authorized
    case denied
    case restricted

    init(avStatus: AVAuthorizationStatus) {
        switch avStatus {
        case .notDetermined:
            self = .notDetermined
        case .authorized:
            self = .authorized
        case .denied:
            self = .denied
        case .restricted:
            self = .restricted
        @unknown default:
            self = .denied
        }
    }
}

enum CameraInterruptionReason: String, Equatable, Sendable {
    case inBackground
    case audioInUse
    case videoInUse
    case multipleForegroundApps
    case systemPressure
    case unknown

    init(avReasonRawValue: Int?) {
        guard let raw = avReasonRawValue,
              let reason = AVCaptureSession.InterruptionReason(rawValue: raw) else {
            self = .unknown
            return
        }
        switch reason {
        case .videoDeviceNotAvailableInBackground:
            self = .inBackground
        case .audioDeviceInUseByAnotherClient:
            self = .audioInUse
        case .videoDeviceInUseByAnotherClient:
            self = .videoInUse
        case .videoDeviceNotAvailableWithMultipleForegroundApps:
            self = .multipleForegroundApps
        case .videoDeviceNotAvailableDueToSystemPressure:
            self = .systemPressure
        default:
            self = .unknown
        }
    }

    var displayMessage: String {
        switch self {
        case .inBackground:
            "Camera paused while app is in background."
        case .audioInUse:
            "Audio device is in use by another app."
        case .videoInUse:
            "Camera is currently in use by another app."
        case .multipleForegroundApps:
            "Camera unavailable in multitasking mode."
        case .systemPressure:
            "Camera paused due to system thermal or power pressure."
        case .unknown:
            "Camera session was temporarily interrupted."
        }
    }
}

enum CameraSessionState: Equatable, Sendable {
    case idle
    case configuring
    case running
    case interrupted(CameraInterruptionReason)
    case simulatorUnavailable
    case failed(String)

    var statusLabel: String {
        switch self {
        case .idle: "STANDBY"
        case .configuring: "STARTING"
        case .running: "LIVE"
        case .interrupted: "PAUSED"
        case .simulatorUnavailable: "SIMULATOR"
        case .failed: "ERROR"
        }
    }
}

struct CameraLensDescriptor: Identifiable, Equatable, Sendable {
    let id: String
    let localizedName: String
    let shortLabel: String
    let deviceKind: CameraDeviceKind
    let isVirtual: Bool
    let minISO: Float
    let maxISO: Float
    let minExposureSeconds: Double
    let maxExposureSeconds: Double
    let minExposureBias: Float
    let maxExposureBias: Float
    let maxWhiteBalanceGain: Float
    let maxPhotoWidth: Int32
    let maxPhotoHeight: Int32
    let supportsBayerRAW: Bool
    let supportsProRAW: Bool

    var maxPhotoMegapixels: Int {
        let pixels = Double(maxPhotoWidth) * Double(maxPhotoHeight)
        guard pixels > 0 else { return 12 }
        return Int((pixels / 1_000_000.0).rounded())
    }

    var availableFormats: [CaptureOutputFormat] {
        var formats: [CaptureOutputFormat] = [.heif, .jpeg]
        if supportsBayerRAW {
            formats.append(.bayerRAW)
        }
        if supportsProRAW {
            formats.append(.appleProRAW)
        }
        if supportsBayerRAW || supportsProRAW {
            formats.append(.rawPlusHEIF)
        }
        return formats
    }
}

enum CameraEngineError: LocalizedError, Sendable {
    case noCameraAvailable
    case lensNotFound
    case cannotAddVideoInput
    case cannotAddPhotoOutput
    case controllerDeallocated
    case inputCreationFailed(String)
    case formatUnavailable(String)
    case captureFailed(String)

    var errorDescription: String? {
        switch self {
        case .noCameraAvailable:
            "No compatible back camera was found on this device."
        case .lensNotFound:
            "Selected lens is no longer available."
        case .cannotAddVideoInput:
            "Unable to attach the camera input to the capture session."
        case .cannotAddPhotoOutput:
            "Unable to attach the photo output to the capture session."
        case .controllerDeallocated:
            "Camera controller was released during configuration."
        case .inputCreationFailed(let detail):
            "Could not open camera device: \(detail)"
        case .formatUnavailable(let detail):
            "Capture format unavailable: \(detail)"
        case .captureFailed(let detail):
            "Photo capture failed: \(detail)"
        }
    }
}
