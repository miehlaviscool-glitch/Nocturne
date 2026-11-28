import Foundation
import Observation
import UIKit

struct CaptureSessionRecord: Identifiable, Codable, Sendable, Equatable {
    let id: String
    let date: Date
    let presetName: String
    let modeLabel: String
    let lensName: String
    let iso: Float
    let shutterSeconds: Double
    let framesCaptured: Int
    let framesAccepted: Int
    let framesRejectedLucky: Int
    let formatLabel: String
    let exported16BitTIFF: Bool
    let exportedTimelapse: Bool
    let photoAssetID: String?
    let thumbnailFilename: String?

    var isStacked: Bool {
        framesAccepted > 1
    }
}

@Observable
@MainActor
final class SessionGalleryStore {
    private(set) var records: [CaptureSessionRecord] = []

    private let baseDirectory: URL
    private let metadataURL: URL
    private let thumbsDirectory: URL

    init(baseDirectory: URL? = nil) {
        let root: URL
        if let baseDirectory {
            root = baseDirectory
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            root = support.appendingPathComponent("NocturneSessions", isDirectory: true)
        }
        self.baseDirectory = root
        self.metadataURL = root.appendingPathComponent("sessions.json")
        self.thumbsDirectory = root.appendingPathComponent("thumbs", isDirectory: true)
        load()
    }

    func recordCapture(
        presetName: String,
        modeLabel: String,
        lensName: String,
        iso: Float,
        shutterSeconds: Double,
        framesCaptured: Int,
        framesAccepted: Int,
        framesRejectedLucky: Int,
        formatLabel: String,
        exported16BitTIFF: Bool,
        exportedTimelapse: Bool,
        photoAssetID: String?,
        thumbnail: UIImage?
    ) {
        let id = UUID().uuidString
        var thumbName: String?

        if let thumbnail, let jpeg = thumbnail.jpegData(compressionQuality: 0.78) {
            do {
                try FileManager.default.createDirectory(at: thumbsDirectory, withIntermediateDirectories: true)
                let filename = "\(id).jpg"
                try jpeg.write(to: thumbsDirectory.appendingPathComponent(filename), options: [.atomic])
                thumbName = filename
            } catch {
                thumbName = nil
            }
        }

        let record = CaptureSessionRecord(
            id: id,
            date: Date(),
            presetName: presetName,
            modeLabel: modeLabel,
            lensName: lensName,
            iso: iso,
            shutterSeconds: shutterSeconds,
            framesCaptured: framesCaptured,
            framesAccepted: framesAccepted,
            framesRejectedLucky: framesRejectedLucky,
            formatLabel: formatLabel,
            exported16BitTIFF: exported16BitTIFF,
            exportedTimelapse: exportedTimelapse,
            photoAssetID: photoAssetID,
            thumbnailFilename: thumbName
        )

        records.insert(record, at: 0)
        // Keep up to 150 recent sessions locally to keep storage lean
        if records.count > 150 {
            let overflow = records.suffix(from: 150)
            for old in overflow {
                deleteThumbnail(for: old)
            }
            records = Array(records.prefix(150))
        }
        persist()
    }

    func thumbnailImage(for record: CaptureSessionRecord) -> UIImage? {
        guard let filename = record.thumbnailFilename else { return nil }
        let url = thumbsDirectory.appendingPathComponent(filename)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    func delete(id: String) {
        if let record = records.first(where: { $0.id == id }) {
            deleteThumbnail(for: record)
        }
        records.removeAll { $0.id == id }
        persist()
    }

    func clearAll() {
        for record in records {
            deleteThumbnail(for: record)
        }
        records.removeAll()
        persist()
    }

    private func deleteThumbnail(for record: CaptureSessionRecord) {
        guard let filename = record.thumbnailFilename else { return }
        try? FileManager.default.removeItem(at: thumbsDirectory.appendingPathComponent(filename))
    }

    private func load() {
        guard let data = try? Data(contentsOf: metadataURL),
              let decoded = try? JSONDecoder().decode([CaptureSessionRecord].self, from: data) else {
            return
        }
        records = decoded
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted]
            let data = try encoder.encode(records)
            try data.write(to: metadataURL, options: [.atomic])
        } catch {
            // Keep in-memory state.
        }
    }
}
