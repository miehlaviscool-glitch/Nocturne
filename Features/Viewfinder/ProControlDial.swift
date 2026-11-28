import SwiftUI

/// Pro-camera horizontal ruler dial with smooth drag physics and tactile haptic detents.
struct ProControlDial: View {
    let normalizedValue: Double
    let tickCount: Int
    let accentColor: Color
    let accessibilityTitle: String
    let accessibilityValueText: String
    let onChange: (Double) -> Void

    @State private var dragStartValue: Double?
    @State private var lastDetentIndex: Int = -1

    init(
        normalizedValue: Double,
        tickCount: Int = 48,
        accentColor: Color = .accentColor,
        accessibilityTitle: String,
        accessibilityValueText: String,
        onChange: @escaping (Double) -> Void
    ) {
        self.normalizedValue = max(0, min(1, normalizedValue))
        self.tickCount = max(8, tickCount)
        self.accentColor = accentColor
        self.accessibilityTitle = accessibilityTitle
        self.accessibilityValueText = accessibilityValueText
        self.onChange = onChange
    }

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let span = width * 0.78

            ZStack {
                // Ruler tick track
                Canvas { context, size in
                    let centerX = size.width * 0.5
                    let midY = size.height * 0.5
                    let spacing = span / CGFloat(tickCount)
                    let activeOffset = CGFloat(normalizedValue) * span

                    for index in 0...tickCount {
                        let x = centerX + CGFloat(index) * spacing - activeOffset
                        guard x >= 4 && x <= size.width - 4 else { continue }

                        let isMajor = index.isMultiple(of: 4)
                        let height: CGFloat = isMajor ? 18 : 10
                        let distanceFromCenter = abs(x - centerX) / (size.width * 0.5)
                        let fade = max(0.15, 1.0 - distanceFromCenter * 0.85)

                        var path = Path()
                        path.move(to: CGPoint(x: x, y: midY - height * 0.5))
                        path.addLine(to: CGPoint(x: x, y: midY + height * 0.5))

                        context.stroke(
                            path,
                            with: .color(Color.white.opacity(isMajor ? fade * 0.9 : fade * 0.45)),
                            lineWidth: isMajor ? 1.6 : 1.0
                        )
                    }
                }

                // Fixed center indicator needle
                Capsule()
                    .fill(accentColor)
                    .frame(width: 2.5, height: 28)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if dragStartValue == nil {
                            dragStartValue = normalizedValue
                            lastDetentIndex = Int((normalizedValue * Double(tickCount)).rounded())
                            HapticsEngine.shared.prepareDial()
                        }
                        guard let start = dragStartValue else { return }
                        // Dragging left increases the value (natural camera wheel feel)
                        let delta = -Double(value.translation.width) / Double(span)
                        let updated = max(0, min(1, start + delta))
                        let detent = Int((updated * Double(tickCount)).rounded())
                        if detent != lastDetentIndex {
                            lastDetentIndex = detent
                            HapticsEngine.shared.dialTick()
                        }
                        onChange(updated)
                    }
                    .onEnded { _ in
                        dragStartValue = nil
                    }
            )
        }
        .frame(height: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue(accessibilityValueText)
        .accessibilityAdjustableAction { direction in
            let step = 1.0 / Double(tickCount)
            switch direction {
            case .increment:
                onChange(min(1, normalizedValue + step))
            case .decrement:
                onChange(max(0, normalizedValue - step))
            @unknown default:
                break
            }
        }
    }
}
