import SwiftUI

struct StackingProgressOverlay: View {
    let progress: StackingProgressState
    let theme: NocturneTheme
    let onConfirmDarkFrame: () -> Void
    let onSkipDarkFrame: () -> Void
    let onFinishEarly: () -> Void
    let onCancel: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.62)
                .ignoresSafeArea()

            VStack(spacing: 16) {
                if progress.phase == .waitingForDarkFrame {
                    darkFramePromptCard
                } else {
                    liveStackingCard
                }
            }
            .padding(22)
        }
    }

    private var darkFramePromptCard: some View {
        VStack(spacing: 14) {
            Image(systemName: "moon.circle.fill")
                .font(.system(size: 40))
                .foregroundStyle(theme.accent)

            Text("Dark Frame Calibration")
                .font(.headline.weight(.bold))
                .foregroundStyle(theme.primaryText)

            Text("Tightly cover the rear camera lens with your hand or lens cap to map sensor thermal noise and hot pixels before stacking.")
                .font(.subheadline)
                .foregroundStyle(theme.secondaryText)
                .multilineTextAlignment(.center)

            HStack(spacing: 12) {
                Button {
                    HapticsEngine.shared.buttonTap()
                    onSkipDarkFrame()
                } label: {
                    Text("Skip Dark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.primaryText)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(theme.primaryText.opacity(0.14), in: Capsule())
                }

                Button {
                    HapticsEngine.shared.buttonTap()
                    onConfirmDarkFrame()
                } label: {
                    Text("Capture Dark")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(theme.accent, in: Capsule())
                }
            }

            Button("Cancel", role: .cancel, action: onCancel)
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.secondaryText)
        }
        .padding(20)
        .background(theme.hudBackground, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(theme.hudBorder, lineWidth: 1)
        )
    }

    private var liveStackingCard: some View {
        VStack(spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(progress.activeModeName.isEmpty ? "COMPUTATIONAL STACK" : progress.activeModeName.uppercased())
                        .font(.caption.monospaced().weight(.bold))
                        .foregroundStyle(theme.accent)
                    Text(progress.phase.label)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.primaryText)
                }
                Spacer()
                progressRing
            }

            // Live evolving preview of the stacked frames
            ZStack {
                if let live = progress.livePreview {
                    Image(decorative: live, scale: 1.0)
                        .resizable()
                        .scaledToFit()
                        .colorMultiply(theme.isRedNightMode ? Color(red: 1.0, green: 0.25, blue: 0.25) : .white)
                } else {
                    VStack(spacing: 8) {
                        ProgressView()
                            .tint(theme.accent)
                        Text("Building GPU accumulator…")
                            .font(.caption2.monospaced())
                            .foregroundStyle(theme.secondaryText)
                    }
                    .frame(height: 180)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(maxHeight: 240)
            .background(Color.black, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(theme.hudBorder, lineWidth: 1)
            )

            // Metrics row
            HStack(spacing: 14) {
                metricTile(title: "ACCEPTED", value: "\(progress.framesAccepted)/\(progress.targetFrames)")
                if progress.framesRejectedLucky > 0 {
                    metricTile(title: "DROPPED", value: "\(progress.framesRejectedLucky)")
                }
                metricTile(
                    title: "ETA",
                    value: progress.estimatedSecondsRemaining >= 1
                        ? String(format: "%.0fs", progress.estimatedSecondsRemaining)
                        : "<1s"
                )
            }

            // Action buttons
            HStack(spacing: 12) {
                Button(role: .destructive, action: onCancel) {
                    Text("Cancel")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(.red.opacity(0.15), in: Capsule())
                }

                if progress.phase == .stacking && progress.framesAccepted >= 1 {
                    Button(action: onFinishEarly) {
                        Text("Finish & Save")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(theme.accent, in: Capsule())
                    }
                }
            }
        }
        .padding(18)
        .background(theme.hudBackground, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(theme.hudBorder, lineWidth: 1)
        )
    }

    private var progressRing: some View {
        ZStack {
            Circle()
                .stroke(theme.primaryText.opacity(0.15), lineWidth: 4.5)
            Circle()
                .trim(from: 0, to: CGFloat(progress.progressFraction))
                .stroke(theme.accent, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.2), value: progress.progressFraction)
            Text("\(Int((progress.progressFraction * 100).rounded()))%")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(theme.primaryText)
        }
        .frame(width: 44, height: 44)
    }

    private func metricTile(title: String, value: String) -> some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundStyle(theme.secondaryText)
            Text(value)
                .font(.caption.monospaced().weight(.bold))
                .foregroundStyle(theme.primaryText)
        }
        .frame(maxWidth: .infinity)
    }
}
