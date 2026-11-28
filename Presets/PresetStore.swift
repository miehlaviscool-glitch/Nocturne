import Foundation
import Observation

@Observable
@MainActor
final class PresetStore {
    private(set) var customPresets: [CapturePreset] = []
    var selectedPresetID: String = PresetCatalog.standardPro.id

    private let storageURL: URL

    init(storageURL: URL? = nil) {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.storageURL = base
                .appendingPathComponent("Nocturne", isDirectory: true)
                .appendingPathComponent("custom-presets.json")
        }
        loadCustomPresets()
    }

    var allPresets: [CapturePreset] {
        PresetCatalog.allBuiltIn + customPresets
    }

    var selectedPreset: CapturePreset {
        allPresets.first(where: { $0.id == selectedPresetID }) ?? PresetCatalog.standardPro
    }

    func select(_ preset: CapturePreset) {
        selectedPresetID = preset.id
    }

    func saveCustomPreset(_ preset: CapturePreset) {
        var copy = preset
        copy.isBuiltIn = false
        if let idx = customPresets.firstIndex(where: { $0.id == copy.id }) {
            customPresets[idx] = copy
        } else {
            customPresets.append(copy)
        }
        selectedPresetID = copy.id
        persistCustomPresets()
    }

    func duplicateAndCustomize(from base: CapturePreset, newName: String) -> CapturePreset {
        var copy = base
        let cleanName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        let custom = CapturePreset(
            id: "custom-\(UUID().uuidString.prefix(8))",
            name: cleanName.isEmpty ? "\(base.name) Custom" : cleanName,
            shortBadge: String((cleanName.isEmpty ? base.shortBadge : cleanName).prefix(6)).uppercased(),
            symbolName: base.symbolName,
            category: .custom,
            summary: copy.summary,
            lensPreference: copy.lensPreference,
            focus: copy.focus,
            format: copy.format,
            exposure: copy.exposure,
            stacking: copy.stacking,
            postProcessing: copy.postProcessing,
            specialBehavior: copy.specialBehavior,
            guidanceTips: copy.guidanceTips,
            requiresSafetyWarning: copy.requiresSafetyWarning,
            isBuiltIn: false
        )
        copy = custom
        saveCustomPreset(copy)
        return copy
    }

    func deleteCustomPreset(id: String) {
        customPresets.removeAll { $0.id == id }
        if selectedPresetID == id {
            selectedPresetID = PresetCatalog.standardPro.id
        }
        persistCustomPresets()
    }

    private func loadCustomPresets() {
        guard let data = try? Data(contentsOf: storageURL),
              let decoded = try? JSONDecoder().decode([CapturePreset].self, from: data) else {
            return
        }
        customPresets = decoded
    }

    private func persistCustomPresets() {
        do {
            try FileManager.default.createDirectory(
                at: storageURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(customPresets)
            try data.write(to: storageURL, options: [.atomic])
        } catch {
            // Non-fatal persistence error; keep in-memory copy active.
        }
    }
}
