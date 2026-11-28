import SwiftUI

struct PresetEditorSheet: View {
    let basePreset: CapturePreset
    let presetStore: PresetStore
    let onSaved: (CapturePreset) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var lensPreference: LensPreference
    @State private var stackMode: StackMode
    @State private var alignment: AlignmentMode
    @State private var frameCount: Int
    @State private var useDarkFrame: Bool
    @State private var hotPixelRemoval: Bool
    @State private var manualISO: Double
    @State private var useManualISO: Bool
    @State private var manualShutter: Double
    @State private var useManualShutter: Bool
    @State private var infinityFocus: Bool
    @State private var kelvinWB: Double
    @State private var sharpenAmount: Double
    @State private var dehazeAmount: Double
    @State private var export16BitTIFF: Bool

    init(
        basePreset: CapturePreset,
        presetStore: PresetStore,
        onSaved: @escaping (CapturePreset) -> Void
    ) {
        self.basePreset = basePreset
        self.presetStore = presetStore
        self.onSaved = onSaved

        _name = State(initialValue: basePreset.isBuiltIn ? "\(basePreset.name) Custom" : basePreset.name)
        _lensPreference = State(initialValue: basePreset.lensPreference)
        _stackMode = State(initialValue: basePreset.stacking.mode)
        _alignment = State(initialValue: basePreset.stacking.alignment)
        _frameCount = State(initialValue: max(1, basePreset.stacking.frameCount))
        _useDarkFrame = State(initialValue: basePreset.stacking.useDarkFrameSubtraction)
        _hotPixelRemoval = State(initialValue: basePreset.stacking.hotPixelRemoval)
        _useManualISO = State(initialValue: basePreset.exposure.isoMode == "manual")
        _manualISO = State(initialValue: Double(basePreset.exposure.targetISO ?? 800))
        _useManualShutter = State(initialValue: basePreset.exposure.shutterMode == "manual")
        _manualShutter = State(initialValue: basePreset.exposure.targetShutterSeconds ?? 0.5)
        _infinityFocus = State(initialValue: basePreset.focus == .infinityLock)
        _kelvinWB = State(initialValue: Double(basePreset.exposure.whiteBalanceKelvin ?? 4500))
        _sharpenAmount = State(initialValue: Double(basePreset.postProcessing.sharpenAmount))
        _dehazeAmount = State(initialValue: Double(basePreset.postProcessing.dehazeAmount))
        _export16BitTIFF = State(initialValue: basePreset.postProcessing.export16BitTIFF)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Preset Name & Lens") {
                    TextField("Preset Name", text: $name)
                    Picker("Preferred Lens", selection: $lensPreference) {
                        Text("Ultra-Wide (0.5×)").tag(LensPreference.ultraWide)
                        Text("Wide (1×)").tag(LensPreference.wide)
                        Text("Max Telephoto").tag(LensPreference.maxTelephoto)
                        Text("Keep Current").tag(LensPreference.userSelected)
                    }
                    Toggle("Lock Focus to Infinity (∞)", isOn: $infinityFocus)
                }

                Section("Exposure & White Balance") {
                    Toggle("Manual ISO", isOn: $useManualISO)
                    if useManualISO {
                        VStack(alignment: .leading) {
                            Text("ISO \(Int(manualISO.rounded()))")
                                .font(.caption.monospaced())
                            Slider(value: $manualISO, in: 32...6400, step: 16)
                        }
                    }

                    Toggle("Manual Shutter", isOn: $useManualShutter)
                    if useManualShutter {
                        VStack(alignment: .leading) {
                            Text("Shutter: \(ExposureFormatter.formatShutter(manualShutter))")
                                .font(.caption.monospaced())
                            Slider(value: $manualShutter, in: 0.001...1.0)
                        }
                    }

                    VStack(alignment: .leading) {
                        Text("White Balance: \(Int(kelvinWB.rounded()))K")
                            .font(.caption.monospaced())
                        Slider(value: $kelvinWB, in: 2200...9000, step: 100)
                    }
                }

                Section("Computational Stacking") {
                    Picker("Stack Mode", selection: $stackMode) {
                        ForEach(StackMode.allCases, id: \.self) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }

                    if stackMode != .singleFrame {
                        Stepper("Frames: \(frameCount)", value: $frameCount, in: 2...120, step: 2)
                        Picker("Alignment", selection: $alignment) {
                            ForEach(AlignmentMode.allCases, id: \.self) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        Toggle("Dark Frame Calibration", isOn: $useDarkFrame)
                        Toggle("Hot-Pixel Removal", isOn: $hotPixelRemoval)
                    }
                }

                Section("Post-Processing & Output") {
                    VStack(alignment: .leading) {
                        Text(String(format: "Sharpening: %.0f%%", sharpenAmount * 100))
                            .font(.caption.monospaced())
                        Slider(value: $sharpenAmount, in: 0...1.0)
                    }
                    VStack(alignment: .leading) {
                        Text(String(format: "Dehaze / Clarity: %.0f%%", dehazeAmount * 100))
                            .font(.caption.monospaced())
                        Slider(value: $dehazeAmount, in: 0...0.8)
                    }
                    Toggle("Also Export 16-bit TIFF", isOn: $export16BitTIFF)
                }

                if !basePreset.isBuiltIn {
                    Section {
                        Button("Delete Custom Preset", role: .destructive) {
                            presetStore.deleteCustomPreset(id: basePreset.id)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(basePreset.isBuiltIn ? "Save Custom Preset" : "Edit Custom Preset")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        savePreset()
                    }
                    .fontWeight(.bold)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func savePreset() {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = cleanName.isEmpty ? "Custom Preset" : cleanName
        let customID = basePreset.isBuiltIn ? "custom-\(UUID().uuidString.prefix(8))" : basePreset.id

        let updated = CapturePreset(
            id: customID,
            name: finalName,
            shortBadge: String(finalName.prefix(6)).uppercased(),
            symbolName: basePreset.symbolName,
            category: .custom,
            summary: basePreset.summary,
            lensPreference: lensPreference,
            focus: infinityFocus ? .infinityLock : .auto,
            format: basePreset.format,
            exposure: ExposurePresetConfig(
                isoMode: useManualISO ? "manual" : "auto",
                targetISO: useManualISO ? Float(manualISO) : nil,
                shutterMode: useManualShutter ? "manual" : "auto",
                targetShutterSeconds: useManualShutter ? manualShutter : nil,
                preferMaxHardwareShutter: manualShutter >= 0.95,
                exposureBiasEV: basePreset.exposure.exposureBiasEV,
                whiteBalanceKelvin: Int(kelvinWB.rounded()),
                whiteBalanceTint: basePreset.exposure.whiteBalanceTint
            ),
            stacking: StackingPresetConfig(
                mode: stackMode,
                frameCount: stackMode == .singleFrame ? 1 : frameCount,
                alignment: alignment,
                requiresTripod: frameCount >= 10,
                useDarkFrameSubtraction: useDarkFrame,
                hotPixelRemoval: hotPixelRemoval,
                luckyImagingKeepFraction: basePreset.stacking.luckyImagingKeepFraction,
                sigmaThreshold: basePreset.stacking.sigmaThreshold,
                cometDecay: basePreset.stacking.cometDecay,
                hdrBracketEVs: basePreset.stacking.hdrBracketEVs,
                exportTimelapseVideo: basePreset.stacking.exportTimelapseVideo
            ),
            postProcessing: PostProcessingPresetConfig(
                sharpenAmount: Float(sharpenAmount),
                noiseReductionAmount: basePreset.postProcessing.noiseReductionAmount,
                contrastBoost: basePreset.postProcessing.contrastBoost,
                dehazeAmount: Float(dehazeAmount),
                export16BitTIFF: export16BitTIFF
            ),
            specialBehavior: basePreset.specialBehavior,
            guidanceTips: basePreset.guidanceTips,
            requiresSafetyWarning: basePreset.requiresSafetyWarning,
            isBuiltIn: false
        )

        presetStore.saveCustomPreset(updated)
        onSaved(updated)
        dismiss()
    }
}
