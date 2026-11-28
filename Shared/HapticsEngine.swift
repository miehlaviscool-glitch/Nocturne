import UIKit

@MainActor
final class HapticsEngine {
    static let shared = HapticsEngine()

    private let selectionGenerator = UISelectionFeedbackGenerator()
    private let lightImpact = UIImpactFeedbackGenerator(style: .light)
    private let mediumImpact = UIImpactFeedbackGenerator(style: .medium)
    private let notificationGenerator = UINotificationFeedbackGenerator()

    private init() {}

    func prepareDial() {
        selectionGenerator.prepare()
    }

    func dialTick() {
        selectionGenerator.selectionChanged()
        selectionGenerator.prepare()
    }

    func buttonTap() {
        lightImpact.impactOccurred()
    }

    func shutterPress() {
        mediumImpact.impactOccurred()
    }

    func success() {
        notificationGenerator.notificationOccurred(.success)
    }

    func warning() {
        notificationGenerator.notificationOccurred(.warning)
    }
}
