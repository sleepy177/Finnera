import AVFoundation
import CoreLocation
import ImageIO
import Photos

enum MediaExport {
    enum Failure: LocalizedError {
        case permission, write
        var errorDescription: String? {
            self == .permission ? "请在设置中允许添加照片" : "无法写入系统相册，已保留原文件"
        }
    }

    /// The camera does not embed location by default. The Photos record owns the opt-in location.
    /// Merge only photographic fields into new renders, never GPS, thumbnails or stale orientation.
    static func photographicMetadata(_ data: Data, source original: Data) -> Data {
        guard original != data,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let master = CGImageSourceCreateWithData(original as CFData, nil),
              let type = CGImageSourceGetType(source),
              let capture = CGImageSourceCopyPropertiesAtIndex(master, 0, nil) as? [String: Any]
        else { return data }
        let buffer = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(buffer, type, 1, nil) else { return data }
        var properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] ?? [:]
        if var exif = capture[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            exif[kCGImagePropertyExifPixelXDimension as String] = properties[kCGImagePropertyPixelWidth as String]
            exif[kCGImagePropertyExifPixelYDimension as String] = properties[kCGImagePropertyPixelHeight as String]
            properties[kCGImagePropertyExifDictionary as String] = exif
        }
        if var tiff = capture[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            tiff.removeValue(forKey: kCGImagePropertyTIFFOrientation as String)
            properties[kCGImagePropertyTIFFDictionary as String] = tiff
        }
        CGImageDestinationAddImageFromSource(dest, source, 0, properties as CFDictionary)
        return CGImageDestinationFinalize(dest) ? buffer as Data : data
    }

    private static func authorize() async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw Failure.permission }
    }
    private final class Receipt: @unchecked Sendable { var id: String? }
    @discardableResult static func photo(_ packet: PhotoPacket) async throws -> String? {
        try await authorize()
        let receipt = Receipt()
        let data = packet.motion == nil ? photographicMetadata(packet.image, source: packet.original) : packet.image
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.creationDate = packet.date
            if let lat = packet.latitude, let lon = packet.longitude {
                request.location = CLLocation(latitude: lat, longitude: lon)
            }
            if let raw = packet.raw {
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = "Finnera.dng"
                request.addResource(with: .photo, data: raw, options: options)
                if raw != data { request.addResource(with: .alternatePhoto, data: data, options: nil) }
            } else {
                request.addResource(with: .photo, data: data, options: nil)
                if let motion = packet.motion { request.addResource(with: .pairedVideo, fileURL: motion, options: nil) }
            }
            receipt.id = request.placeholderForCreatedAsset?.localIdentifier
        }
        return receipt.id
    }

    @discardableResult static func movie(_ url: URL) async throws -> String? {
        try await authorize()
        let receipt = Receipt()
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .video, fileURL: url, options: nil)
            receipt.id = request.placeholderForCreatedAsset?.localIdentifier
        }
        return receipt.id
    }
}
