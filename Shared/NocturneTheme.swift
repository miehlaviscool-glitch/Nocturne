import Observation
import SwiftUI
import UIKit

enum GridOverlayType: String, Codable, Sendable, CaseIterable, Identifiable {
    case off = "Off"
    case ruleOfThirds = "Thirds"
    case goldenRatio = "Golden φ"
    case crosshair = "Crosshair"

    var id: String { rawValue }
}

struct ViewfinderAidsConfig: Codable, Sendable, Equatable {
    var showHistogram: Bool = true
    var focusPeakingEnabled: Bool = false
    var zebrasEnabled: Bool = false
    var zebraThreshold: Float = 0.95
    var showHorizonLevel: Bool = true
    var gridType: GridOverlayType = .ruleOfThirds
    var focusLoupeEnabled: Bool = false
    var redNightModeEnabled: Bool = false
}

/// Centralized color tokens supporting normal dark pro-camera mode and deep-red dark-adaptation Night Vision mode.
@Observable
@MainActor
final class NocturneTheme {
    var isRedNightMode: Bool = false {
        didSet {
            if isRedNightMode != oldValue {
                applyScreenDimming(enabled: isRedNightMode)
            }
        }
    }

    private var savedBrightness: CGFloat?

    var accent: Color {
        isRedNightMode ? Color(red: 0.88, green: 0.14, blue: 0.14) : Color.accentColor
    }

    var primaryText: Color {
        isRedNightMode ? Color(red: 0.92, green: 0.22, blue: 0.22) : Color.white
    }

    var secondaryText: Color {
        isRedNightMode ? Color(red: 0.65, green: 0.14, blue: 0.14) : Color.white.opacity(0.72)
    }

    var hudBackground: Color {
        isRedNightMode ? Color(red: 0.10, green: 0.01, blue: 0.01).opacity(0.88) : Color.black.opacity(0.68)
    }

    var hudBorder: Color {
        isRedNightMode ? Color(red: 0.55, green: 0.08, blue: 0.08).opacity(0.6) : Color.white.opacity(0.16)
    }

    var positiveTint: Color {
        isRedNightMode ? Color(red: 0.90, green: 0.18, blue: 0.18) : Color.green
    }

    var warningTint: Color {
        isRedNightMode ? Color(red: 0.96, green: 0.28, blue: 0.18) : Color.orange
    }

    var levelLockedTint: Color {
        isRedNightMode ? Color(red: 0.95, green: 0.22, blue: 0.22) : Color.green
    }

    func restoreBrightnessIfNeeded() {
        guard let saved = savedBrightness else { return }
        activeScreen?.brightness = saved
        savedBrightness = nil
    }

    func reapplyBrightnessIfNeeded() {
        if isRedNightMode {
            applyScreenDimming(enabled: true)
        }
    }

    private func applyScreenDimming(enabled: Bool) {
        #if targetEnvironment(simulator)
        return
        #else
        guard let screen = activeScreen else { return }
        if enabled {
            if savedBrightness == nil {
                savedBrightness = screen.brightness
            }
            screen.brightness = min(screen.brightness, 0.18)
        } else {
            restoreBrightnessIfNeeded()
        }
        #endif
    }

    private var activeScreen: UIScreen? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.screen
    }
}
