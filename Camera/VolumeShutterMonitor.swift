import AVFoundation
import MediaPlayer
import SwiftUI
import UIKit

/// Monitors hardware volume button presses to trigger the camera shutter cleanly without private APIs.
@MainActor
final class VolumeShutterMonitor {
    private var observation: NSKeyValueObservation?
    private var lastVolume: Float = 0.5
    private var isActive = false
    private var ignoreNextChange = false
    private var lastTriggerTime: Date = .distantPast
    private weak var hiddenSlider: UISlider?

    var onVolumeShutterPressed: (@MainActor () -> Void)?

    func attachSlider(_ slider: UISlider?) {
        self.hiddenSlider = slider
    }

    func start() {
        #if targetEnvironment(simulator)
        return
        #else
        guard !isActive else { return }
        isActive = true

        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.ambient, options: [.mixWithOthers])
        try? session.setActive(true)

        let current = session.outputVolume
        // Keep away from 0.0 / 1.0 endpoints so both up and down buttons always produce a delta.
        let safeLevel: Float = (current <= 0.05 || current >= 0.95) ? 0.5 : current
        lastVolume = safeLevel
        if safeLevel != current {
            resetSystemVolume(to: safeLevel)
        }

        observation = session.observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            let newVol = change.newValue ?? 0.5
            Task { @MainActor [weak self] in
                self?.handleVolumeChange(newVol)
            }
        }
        #endif
    }

    func stop() {
        isActive = false
        observation?.invalidate()
        observation = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    private func handleVolumeChange(_ newVolume: Float) {
        guard isActive else { return }
        if ignoreNextChange {
            ignoreNextChange = false
            return
        }
        guard abs(newVolume - lastVolume) > 0.001 else { return }

        let now = Date()
        if now.timeIntervalSince(lastTriggerTime) > 0.35 {
            lastTriggerTime = now
            onVolumeShutterPressed?()
        }
        resetSystemVolume(to: lastVolume)
    }

    private func resetSystemVolume(to level: Float) {
        guard let slider = hiddenSlider else { return }
        ignoreNextChange = true
        slider.value = level
    }
}

/// Invisible MPVolumeView host that hides the system volume HUD while Nocturne is foregrounded.
struct HiddenVolumeButtonView: UIViewRepresentable {
    let monitor: VolumeShutterMonitor

    func makeUIView(context: Context) -> MPVolumeView {
        let volumeView = MPVolumeView(frame: CGRect(x: -1000, y: -1000, width: 1, height: 1))
        volumeView.alpha = 0.001
        volumeView.isUserInteractionEnabled = false
        if let slider = volumeView.subviews.first(where: { $0 is UISlider }) as? UISlider {
            monitor.attachSlider(slider)
        }
        return volumeView
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {
        if let slider = uiView.subviews.first(where: { $0 is UISlider }) as? UISlider {
            monitor.attachSlider(slider)
        }
    }
}
