import AVFoundation
import SwiftUI
import UIKit

final class PreviewLayerHostView: UIView {
    override class var layerClass: AnyClass {
        AVCaptureVideoPreviewLayer.self
    }

    var videoPreviewLayer: AVCaptureVideoPreviewLayer {
        guard let previewLayer = layer as? AVCaptureVideoPreviewLayer else {
            fatalError("Expected AVCaptureVideoPreviewLayer backing layer.")
        }
        return previewLayer
    }

    var onFocusGesture: (@MainActor (_ devicePoint: CGPoint, _ viewPoint: CGPoint, _ lockAEAF: Bool) -> Void)?
    var onRotationAngleChanged: (@MainActor (CGFloat) -> Void)?

    private var hasInstalledGestures = false

    override func didMoveToWindow() {
        super.didMoveToWindow()
        installGesturesIfNeeded()
        updateVideoRotationAngle()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateVideoRotationAngle()
    }

    func updateVideoRotationAngle() {
        let orientation = window?.windowScene?.interfaceOrientation ?? .portrait
        let angle = Self.rotationAngle(for: orientation)
        onRotationAngleChanged?(angle)

        guard let connection = videoPreviewLayer.connection else { return }
        if connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
    }

    private func installGesturesIfNeeded() {
        guard !hasInstalledGestures else { return }
        hasInstalledGestures = true

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.45
        tap.require(toFail: longPress)

        addGestureRecognizer(tap)
        addGestureRecognizer(longPress)
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        let viewPoint = recognizer.location(in: self)
        let devicePoint = videoPreviewLayer.captureDevicePointConverted(fromLayerPoint: viewPoint)
        onFocusGesture?(devicePoint, viewPoint, false)
    }

    @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else { return }
        let viewPoint = recognizer.location(in: self)
        let devicePoint = videoPreviewLayer.captureDevicePointConverted(fromLayerPoint: viewPoint)
        onFocusGesture?(devicePoint, viewPoint, true)
    }

    static func rotationAngle(for interfaceOrientation: UIInterfaceOrientation) -> CGFloat {
        switch interfaceOrientation {
        case .portrait:
            90
        case .portraitUpsideDown:
            270
        case .landscapeRight:
            0
        case .landscapeLeft:
            180
        default:
            90
        }
    }
}

struct CameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession
    var videoGravity: AVLayerVideoGravity = .resizeAspectFill
    var onFocusGesture: (@MainActor (_ devicePoint: CGPoint, _ viewPoint: CGPoint, _ lockAEAF: Bool) -> Void)?
    var onRotationAngleChanged: (@MainActor (CGFloat) -> Void)?

    func makeUIView(context: Context) -> PreviewLayerHostView {
        let view = PreviewLayerHostView()
        view.backgroundColor = .black
        view.videoPreviewLayer.session = session
        view.videoPreviewLayer.videoGravity = videoGravity
        view.onFocusGesture = onFocusGesture
        view.onRotationAngleChanged = onRotationAngleChanged
        view.updateVideoRotationAngle()
        return view
    }

    func updateUIView(_ uiView: PreviewLayerHostView, context: Context) {
        if uiView.videoPreviewLayer.session !== session {
            uiView.videoPreviewLayer.session = session
        }
        if uiView.videoPreviewLayer.videoGravity != videoGravity {
            uiView.videoPreviewLayer.videoGravity = videoGravity
        }
        uiView.onFocusGesture = onFocusGesture
        uiView.onRotationAngleChanged = onRotationAngleChanged
        uiView.updateVideoRotationAngle()
    }
}
