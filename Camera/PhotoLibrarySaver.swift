import CoreLocation
import Foundation
import ImageIO
import Photos
import UIKit
import UniformTypeIdentifiers

struct CapturedPhotoPayload: Sendable {
    let processedData: Data?
    let processedUTType: UTType?
    let rawData: Data?
    let captureDate: Date
    let location: GeoCoordinateSnapshot?
    let lensName: String
    let iso: Float
    let shutterSeconds: Double
}

enum PhotoSaveError: LocalizedError, Sendable {
    case permissionDenied
    case emptyPayload
    case saveFailed(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            "Photos access was denied. Enable Add Photos permission in Settings to save captures."
        case .emptyPayload:
            "No image data was produced for this capture."
        case .saveFailed(let detail):
            "Could not save photo to library: \(detail)"
        }
    }
}

private final class LockedStringBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?

    func set(_ newValue: String?) {
        lock.lock()
        value = newValue
        lock.unlock()
    }

    func get() -> String? {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

actor PhotoLibrarySaver {
    func ensureAddPermission() async -> Bool {
        let current = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        switch current {
        case .authorized, .limited:
            return true
        case .notDetermined:
            let updated = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            return updated == .authorized || updated == .limited
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }

    func save(payload: CapturedPhotoPayload) async throws -> String {
        guard await ensureAddPermission() else {
            throw PhotoSaveError.permissionDenied
        }
        guard payload.processedData != nil || payload.rawData != nil else {
            throw PhotoSaveError.emptyPayload
        }

        let processedWithGPS: Data? = if let processed = payload.processedData {
            Self.injectingMetadata(
                into: processed,
                utType: payload.processedUTType ?? .heic,
                location: payload.location,
                captureDate: payload.captureDate
            ) ?? processed
        } else {
            nil
        }

        let rawData = payload.rawData
        let locationSnapshot = payload.location
        let captureDate = payload.captureDate
        let processedUTIdentifier = (payload.processedUTType ?? .heic).identifier
        let idBox = LockedStringBox()

        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.creationDate = captureDate
            if let locationSnapshot {
                request.location = locationSnapshot.makeCLLocation()
            }

            if let processedWithGPS, let rawData {
                let primaryOptions = PHAssetResourceCreationOptions()
                primaryOptions.uniformTypeIdentifier = processedUTIdentifier
                request.addResource(with: .photo, data: processedWithGPS, options: primaryOptions)

                let rawOptions = PHAssetResourceCreationOptions()
                rawOptions.uniformTypeIdentifier = UTType.rawImage.identifier
                request.addResource(with: .alternatePhoto, data: rawData, options: rawOptions)
            } else if let processedWithGPS {
                let options = PHAssetResourceCreationOptions()
                options.uniformTypeIdentifier = processedUTIdentifier
                request.addResource(with: .photo, data: processedWithGPS, options: options)
            } else if let rawData {
                let rawOptions = PHAssetResourceCreationOptions()
                rawOptions.uniformTypeIdentifier = UTType.rawImage.identifier
                request.addResource(with: .photo, data: rawData, options: rawOptions)
            }

            idBox.set(request.placeholderForCreatedAsset?.localIdentifier)
        }

        return idBox.get() ?? UUID().uuidString
    }

    func saveStackedOutput(
        _ output: StackedOutputPayload,
        location: GeoCoordinateSnapshot?,
        captureDate: Date = Date()
    ) async throws -> String {
        guard await ensureAddPermission() else {
            throw PhotoSaveError.permissionDenied
        }

        let heifWithMeta = Self.injectingMetadata(
            into: output.heifData,
            utType: .heic,
            location: location,
            captureDate: captureDate
        ) ?? output.heifData

        let tiffData = output.tiff16BitData
        let idBox = LockedStringBox()

        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.creationDate = captureDate
            if let location {
                request.location = location.makeCLLocation()
            }

            let heifOptions = PHAssetResourceCreationOptions()
            heifOptions.uniformTypeIdentifier = UTType.heic.identifier
            request.addResource(with: .photo, data: heifWithMeta, options: heifOptions)

            if let tiffData {
                let tiffRequest = PHAssetCreationRequest.forAsset()
                tiffRequest.creationDate = captureDate
                if let location {
                    tiffRequest.location = location.makeCLLocation()
                }
                let tiffOptions = PHAssetResourceCreationOptions()
                tiffOptions.uniformTypeIdentifier = UTType.tiff.identifier
                tiffRequest.addResource(with: .photo, data: tiffData, options: tiffOptions)
            }

            idBox.set(request.placeholderForCreatedAsset?.localIdentifier)
        }

        return idBox.get() ?? UUID().uuidString
    }

    nonisolated static func makeThumbnail(from payload: CapturedPhotoPayload, maxPixelSize: Int = 240) -> UIImage? {
        let data = payload.processedData ?? payload.rawData
        guard let data,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }

    nonisolated static func injectingMetadata(
        into data: Data,
        utType: UTType,
        location: GeoCoordinateSnapshot?,
        captureDate: Date
    ) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        let destinationData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            destinationData,
            utType.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }

        var metadata = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
        var tiff = (metadata[kCGImagePropertyTIFFDictionary] as? [CFString: Any]) ?? [:]
        tiff[kCGImagePropertyTIFFSoftware] = "Nocturne Pro Astro Camera"
        metadata[kCGImagePropertyTIFFDictionary] = tiff

        if let location {
            metadata[kCGImagePropertyGPSDictionary] = gpsDictionary(for: location, date: captureDate)
        }

        CGImageDestinationAddImageFromSource(destination, source, 0, metadata as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }
        return destinationData as Data
    }

    nonisolated static func gpsDictionary(for location: GeoCoordinateSnapshot, date: Date) -> [CFString: Any] {
        let lat = location.latitude
        let lon = location.longitude

        let dateFormatter = DateFormatter()
        dateFormatter.calendar = Calendar(identifier: .gregorian)
        dateFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        dateFormatter.dateFormat = "yyyy:MM:dd"

        let timeFormatter = DateFormatter()
        timeFormatter.calendar = Calendar(identifier: .gregorian)
        timeFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        timeFormatter.dateFormat = "HH:mm:ss.SS"

        var gps: [CFString: Any] = [
            kCGImagePropertyGPSLatitude: abs(lat),
            kCGImagePropertyGPSLatitudeRef: lat >= 0 ? "N" : "S",
            kCGImagePropertyGPSLongitude: abs(lon),
            kCGImagePropertyGPSLongitudeRef: lon >= 0 ? "E" : "W",
            kCGImagePropertyGPSDateStamp: dateFormatter.string(from: date),
            kCGImagePropertyGPSTimeStamp: timeFormatter.string(from: date)
        ]

        if location.verticalAccuracy >= 0 {
            gps[kCGImagePropertyGPSAltitude] = abs(location.altitude)
            gps[kCGImagePropertyGPSAltitudeRef] = location.altitude >= 0 ? 0 : 1
        }

        return gps
    }
}
