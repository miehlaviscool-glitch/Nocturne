import SwiftUI

struct OnboardingView: View {
    let theme: NocturneTheme
    let onFinish: () -> Void

    @State private var pageIndex: Int = 0

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.04, green: 0.06, blue: 0.14), Color.black],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                TabView(selection: $pageIndex) {
                    welcomeAndPermissionsPage
                        .tag(0)
                    howToShootMoonPage
                        .tag(1)
                    howToShootStarsPage
                        .tag(2)
                }
                .tabViewStyle(.page(indexDisplayMode: .always))

                VStack(spacing: 12) {
                    Button {
                        HapticsEngine.shared.buttonTap()
                        if pageIndex < 2 {
                            withAnimation { pageIndex += 1 }
                        } else {
                            onFinish()
                        }
                    } label: {
                        Text(pageIndex < 2 ? "Continue" : "Start Shooting")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(theme.accent, in: Capsule())
                    }

                    if pageIndex < 2 {
                        Button("Skip Guide") {
                            onFinish()
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.65))
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 28)
            }
        }
        .preferredColorScheme(.dark)
    }

    private var welcomeAndPermissionsPage: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(systemName: "moon.stars.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(theme.accent)
                    .padding(.top, 28)

                Text("Welcome to Nocturne")
                    .font(.title.weight(.bold))
                    .foregroundStyle(.white)

                Text("100% offline pro manual camera, Metal frame stacker, and sky planner built for dark fields.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.75))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)

                VStack(alignment: .leading, spacing: 12) {
                    permissionRow(icon: "camera.fill", title: "Camera", detail: "Direct physical-lens manual ISO, shutter, focus, RAW/ProRAW, and burst stacking.")
                    permissionRow(icon: "photo.on.rectangle", title: "Photos (Add-Only)", detail: "Saves HEIF, Bayer RAW/ProRAW DNG, 16-bit TIFF stacks, and Star Trails timelapses.")
                    permissionRow(icon: "location.fill", title: "Offline GPS", detail: "Calculates Sun, Moon, and Milky Way positions locally with zero internet access.")
                    permissionRow(icon: "gyroscope", title: "Motion & Compass", detail: "Drives the digital horizon level, Tripod Lock detector, and live AR sky overlay.")
                }
                .padding(16)
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.horizontal, 20)
            }
        }
    }

    private var howToShootMoonPage: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(systemName: "moon.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(theme.accent)
                    .padding(.top, 28)

                Text("How to Shoot the Moon")
                    .font(.title.weight(.bold))
                    .foregroundStyle(.white)

                Text("Most phone cameras blow out the Moon into a featureless white disc because they meter for the black sky.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.75))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)

                VStack(alignment: .leading, spacing: 12) {
                    tipRow(number: "1", title: "Use the MOON Preset", detail: "Automatically picks max optical telephoto, locks ∞ focus, and sets low ISO (50) + fast shutter (1/500s) for crisp crater detail.")
                    tipRow(number: "2", title: "Spot-Meter & Focus Loupe", detail: "Tap the lunar disk and open the 4× Focus Loupe + Focus Peaking to verify tack-sharp crater rims.")
                    tipRow(number: "3", title: "Lucky Imaging Stack", detail: "Nocturne scores 36 burst frames by Laplacian sharpness, rejects blurry atmospheric shimmer, aligns, and sharpens the best 35%.")
                }
                .padding(16)
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.horizontal, 20)
            }
        }
    }

    private var howToShootStarsPage: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(systemName: "sparkles")
                    .font(.system(size: 56))
                    .foregroundStyle(theme.accent)
                    .padding(.top, 28)

                Text("Stars, Milky Way & Trails")
                    .font(.title.weight(.bold))
                    .foregroundStyle(.white)

                Text("iPhones cap single exposures around 1 second — Nocturne stacks dozens of aligned frames on the GPU for true 30–60s+ astro depth.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.75))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)

                VStack(alignment: .leading, spacing: 12) {
                    tipRow(number: "1", title: "Wait for Green TRIPOD Lock", detail: "Brace on a tripod until the HUD turns TRIPOD. Enable RED Night Mode to protect dark-adapted eyes.")
                    tipRow(number: "2", title: "Find the Core with SKY & AR", detail: "Open Tonight Sky Planner for darkness windows and toggle AR to aim directly at the Milky Way Galactic Core.")
                    tipRow(number: "3", title: "Dark Frame + Sigma Clipping", detail: "Cover the lens for 1 dark frame to erase sensor glow; Welford sigma-clipping removes passing satellites automatically.")
                }
                .padding(16)
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.horizontal, 20)
            }
        }
    }

    private func permissionRow(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(theme.accent)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.72))
            }
        }
    }

    private func tipRow(number: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(number)
                .font(.caption.monospaced().weight(.black))
                .foregroundStyle(.black)
                .frame(width: 24, height: 24)
                .background(theme.accent, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.72))
            }
        }
    }
}
