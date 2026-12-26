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
            let photo = try render(source, maximum: 5_120, quality: 0.94)
            let small = try render(source, maximum: 240, quality: 0.72)
            return Self(data: photo, thumbnail: small)
        }.value
    }

    private static func render(_ source: CGImageSource, maximum: Int, quality: Double) throws -> Data {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximum
        ]
        let output = NSMutableData()
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let destination = CGImageDestinationCreateWithData(
                output as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil
              ) else { throw RenderError.encoding }
        let settings = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        CGImageDestinationAddImage(destination, image, settings)
        guard CGImageDestinationFinalize(destination) else { throw RenderError.encoding }
        return output as Data
    }
}
