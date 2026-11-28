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

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateVideoRotationAngle()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateVideoRotationAngle()
    }

    func updateVideoRotationAngle() {
        guard let connection = videoPreviewLayer.connection else { return }
        let orientation = window?.windowScene?.interfaceOrientation ?? .portrait
        let angle = Self.rotationAngle(for: orientation)
        if connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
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
        @unknown default:
            90
        }
    }
}

struct CameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession
    var videoGravity: AVLayerVideoGravity = .resizeAspectFill

    func makeUIView(context: Context) -> PreviewLayerHostView {
        let view = PreviewLayerHostView()
        view.backgroundColor = .black
        view.videoPreviewLayer.session = session
        view.videoPreviewLayer.videoGravity = videoGravity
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
        uiView.updateVideoRotationAngle()
    }
}
