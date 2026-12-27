import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Only regenerated pixels cross the family boundary. Never copy source metadata,
/// EXIF (including GPS), OCR, crop history, notes or reminders into a shared record.
struct FamilyImage: Sendable {
    private enum RenderError: Error { case unreadable, encoding }
    let data: Data
    let thumbnail: Data

    static func prepare(_ read: @escaping @Sendable () throws -> Data) async throws -> Self {
        try await Task.detached(priority: .userInitiated) {
            let bytes = try read()
            try Task.checkCancellation()
            guard let source = CGImageSourceCreateWithData(bytes as CFData, nil) else {
                throw RenderError.unreadable
            }
            var photo = try render(source, maximum: 2560, quality: 0.88)
            for edge in [2048, 1600, 1280, 960, 640] where photo.count > FamilyStore.maxBytes - 28 {
                photo = try render(source, maximum: edge, quality: 0.8)
            }
            guard photo.count <= FamilyStore.maxBytes - 28 else { throw RenderError.encoding }
            let small = try render(source, maximum: 240, quality: 0.72)
            return Self(data: photo, thumbnail: small)
        }.value
    }

    static func albumCopy(from file: URL) async throws -> Self {
        try await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { throw RenderError.unreadable }
            let small = try render(source, maximum: 240, quality: 0.55)
            for edge in [1600, 1280, 960, 640] {
                let heic = try? render(source, maximum: edge, quality: 0.45, format: .heic)
                let data = try heic ?? render(source, maximum: edge, quality: 0.65)
                if data.count <= 300_000 { return Self(data: data, thumbnail: small) }
            }
            throw RenderError.encoding
        }.value
    }

    private static func render(_ source: CGImageSource, maximum: Int, quality: Double,
                               format: UTType = .jpeg) throws -> Data {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximum
        ]
        let output = NSMutableData()
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let destination = CGImageDestinationCreateWithData(
                output as CFMutableData, format.identifier as CFString, 1, nil
              ) else { throw RenderError.encoding }
        let settings = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        CGImageDestinationAddImage(destination, image, settings)
        guard CGImageDestinationFinalize(destination) else { throw RenderError.encoding }
        return output as Data
    }
}
