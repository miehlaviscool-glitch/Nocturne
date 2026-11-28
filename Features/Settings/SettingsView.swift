import SwiftUI

struct SettingsView: View {
    let settingsStore: AppSettingsStore
    let cameraEngine: CameraEngine
    let theme: NocturneTheme
    let onReplayOnboarding: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Capture & Formats") {
                    Picker("Default Format", selection: Binding(
                        get: { settingsStore.data.defaultFormat },
                        set: {
                            settingsStore.data.defaultFormat = $0
                            settingsStore.apply(to: cameraEngine, theme: theme)
                        }
                    )) {
                        ForEach(CaptureOutputFormat.allCases) { format in
                            Text(format.displayName).tag(format)
                        }
                    }

                    Toggle("Embed GPS Location in EXIF", isOn: Binding(
                        get: { settingsStore.data.locationTaggingEnabled },
                        set: {
                            settingsStore.data.locationTaggingEnabled = $0
                            settingsStore.apply(to: cameraEngine, theme: theme)
                        }
                    ))

                    Toggle("Shutter Audio Click", isOn: Binding(
                        get: { settingsStore.data.shutterSoundEnabled },
                        set: {
                            settingsStore.data.shutterSoundEnabled = $0
                            settingsStore.apply(to: cameraEngine, theme: theme)
                        }
                    ))
                }

                Section("Computational Stacking") {
                    Picker("Quality vs Speed", selection: Binding(
                        get: { settingsStore.data.stackingQuality },
                        set: {
                            settingsStore.data.stackingQuality = $0
                            settingsStore.apply(to: cameraEngine, theme: theme)
                        }
                    )) {
                        ForEach(StackingQualityPreference.allCases) { q in
                            Text("\(q.rawValue) (\(q.maxWorkingDimension)px)").tag(q)
                        }
                    }

                    Toggle("Always Also Save 16-bit TIFF", isOn: Binding(
                        get: { settingsStore.data.alwaysExport16BitTIFF },
                        set: {
                            settingsStore.data.alwaysExport16BitTIFF = $0
                            settingsStore.apply(to: cameraEngine, theme: theme)
                        }
                    ))

                    Toggle("Log Captures in In-App Gallery", isOn: Binding(
                        get: { settingsStore.data.saveSessionHistory },
                        set: { settingsStore.data.saveSessionHistory = $0 }
                    ))
                }

                Section("Viewfinder Aids & Night Vision") {
                    Toggle("Red Night-Vision UI Mode", isOn: Binding(
                        get: { settingsStore.data.redNightModeEnabled },
                        set: {
                            settingsStore.data.redNightModeEnabled = $0
                            settingsStore.apply(to: cameraEngine, theme: theme)
                        }
                    ))

                    Picker("Composition Grid", selection: Binding(
                        get: { settingsStore.data.gridType },
                        set: {
                            settingsStore.data.gridType = $0
                            settingsStore.apply(to: cameraEngine, theme: theme)
                        }
                    )) {
                        ForEach(GridOverlayType.allCases) { grid in
                            Text(grid.rawValue).tag(grid)
                        }
                    }

                    Toggle("Live RGB/Luma Histogram", isOn: Binding(
                        get: { settingsStore.data.showHistogram },
                        set: {
                            settingsStore.data.showHistogram = $0
                            settingsStore.apply(to: cameraEngine, theme: theme)
                        }
                    ))

                    Toggle("Digital Horizon Level", isOn: Binding(
                        get: { settingsStore.data.showHorizonLevel },
                        set: {
                            settingsStore.data.showHorizonLevel = $0
                            settingsStore.apply(to: cameraEngine, theme: theme)
                        }
                    ))

                    Toggle("Focus Peaking", isOn: Binding(
                        get: { settingsStore.data.focusPeakingEnabled },
                        set: {
                            settingsStore.data.focusPeakingEnabled = $0
                            settingsStore.apply(to: cameraEngine, theme: theme)
                        }
                    ))

                    Toggle("Highlight Zebra Stripes", isOn: Binding(
                        get: { settingsStore.data.zebrasEnabled },
                        set: {
                            settingsStore.data.zebrasEnabled = $0
                            settingsStore.apply(to: cameraEngine, theme: theme)
                        }
                    ))

                    VStack(alignment: .leading) {
                        Text(String(format: "Zebra Threshold: %.0f%%", settingsStore.data.zebraThreshold * 100))
                            .font(.caption.monospaced())
                        Slider(
                            value: Binding(
                                get: { Double(settingsStore.data.zebraThreshold) },
                                set: {
                                    settingsStore.data.zebraThreshold = Float($0)
                                    settingsStore.apply(to: cameraEngine, theme: theme)
                                }
                            ),
                            in: 0.80...0.99,
                            step: 0.01
                        )
                    }
                }

                Section("Guide & About") {
                    Button {
                        dismiss()
                        onReplayOnboarding()
                    } label: {
                        Label("Astro & Moon Field Guide", systemImage: "book.fill")
                    }

                    HStack {
                        Text("Version")
                        Spacer()
                        Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0")
                            .font(.subheadline.monospaced())
                            .foregroundStyle(.secondary)
                    }

                    Text("Nocturne operates 100% offline with zero telemetry or network requests. Single-frame exposures are limited by iPhone hardware (~1s max); multi-second astro exposures are produced via genuine GPU frame stacking.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(theme.accent)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
