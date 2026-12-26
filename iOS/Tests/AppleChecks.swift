import Foundation
import ImageIO
import UniformTypeIdentifiers

@main
struct AppleChecks {
    enum Failure: Error { case image, noSampleLocation, locationLeaked, wrongPages, wrongKeyAccepted }

    static func main() async throws {
        let sources = ["school", "food"].map { URL(fileURLWithPath: "webptest/fixtures/" + $0 + ".jpg") }
        let expected = try sources.map { try Data(contentsOf: $0) }
        let first = try await SealedBackup.create(from: sources)
        let second = try await SealedBackup.create(from: sources)
        let photos = try await first.document.verify(first.recovery)
        guard photos == expected else { throw Failure.wrongPages }
        do {
            _ = try await first.document.verify(second.recovery)
            throw Failure.wrongKeyAccepted
        } catch BackupIssue.authentication {}
        print("Restored both pages byte-for-byte. An unrelated recovery key was rejected.")

        let withLocation = try attachFakeLocation(expected[0])
        guard try hasLocation(withLocation) else { throw Failure.noSampleLocation }
        let post = try await FamilyImage.prepare { withLocation }
        for payload in [post.data, post.thumbnail] {
            guard try !hasLocation(payload) else { throw Failure.locationLeaked }
            _ = try await PageReader.format(of: payload)
        }
        print("Neither the family image nor the preview includes the sample GPS dictionary.")
    }

    static func hasLocation(_ data: Data) throws -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let fields = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { throw Failure.image }
        return fields[kCGImagePropertyGPSDictionary] != nil
    }

    static func attachFakeLocation(_ data: Data) throws -> Data {
        let bytes = NSMutableData()
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let pixels = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let destination = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw Failure.image }
        let gps: [CFString: Any] = [kCGImagePropertyGPSLatitude: 1.25, kCGImagePropertyGPSLatitudeRef: "N",
                                     kCGImagePropertyGPSLongitude: 1.25, kCGImagePropertyGPSLongitudeRef: "E"]
        CGImageDestinationAddImage(destination, pixels, [kCGImagePropertyGPSDictionary: gps] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Failure.image }
        return bytes as Data
    }
}
