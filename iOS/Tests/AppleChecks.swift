import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

@main
struct AppleChecks {
    enum ValidationError: Error { case unreadableIdentifier(String) }
    enum Failure: Error { case image, framing, orientation, noSampleLocation, locationLeaked, wrongPages, wrongKeyAccepted }

    static func main() async throws {
        let now = Date()
        let firstName = AlbumName.suggest(existing: [], now: now)
        let next = AlbumName.suggest(existing: [firstName], now: now)
        precondition(next == firstName + "（2）")
        precondition(AlbumName.suggest(existing: [firstName, next], now: now) == firstName + "（3）")
        precondition(AlbumName.valid("わが家") && !AlbumName.valid("  ") && !AlbumName.valid(String(repeating: "旅", count: 41)))
        let zone = "ObotokFamily-ABCD"
        precondition(AlbumName.display(title: nil, hasShare: false, zoneName: zone) == "共有終了・ABCD")
        for title: String? in [nil, "", "　 \n"] {
            precondition(AlbumName.display(title: title, hasShare: true, zoneName: zone) == "共有アルバム・ABCD")
        }
        precondition(AlbumName.display(title: "家族の写真", hasShare: true, zoneName: zone) == "家族の写真")
        try await checkSquarePhotos()
        try await BackupChecks.run()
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
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        try withLocation.write(to: temp)
        let album = try await FamilyImage.albumCopy(from: temp)
        guard try !hasLocation(album.data), try !hasLocation(album.thumbnail) else { throw Failure.locationLeaked }
        let cases = [("school", "NJ8432"), ("city", "26780492"), ("food", "48392716"), ("device", "DS78241")]
        for (file, number) in cases {
            let url = URL(fileURLWithPath: "webptest/fixtures/" + file + ".jpg")
            let copy = try await FamilyImage.albumCopy(from: url)
            let format = try await PageReader.format(of: copy.data)
            let text = try await PageReader.albumText(copy.data)
            guard text.contains(number) else {
                throw ValidationError.unreadableIdentifier(file)
            }
            guard ["heic", "jpg"].contains(format),
                  copy.data.count <= 300_000, copy.thumbnail.count < 30_000 else { throw Failure.image }
            print("Album \(file): \(format) \(copy.data.count) + \(copy.thumbnail.count) bytes, identifier readable.")
        }
        let post = try await FamilyImage.prepare { withLocation }
        for payload in [post.data, post.thumbnail] {
            guard try !hasLocation(payload) else { throw Failure.locationLeaked }
            _ = try await PageReader.format(of: payload)
        }
        print("Neither the family image nor the preview includes the sample GPS dictionary.")
    }

    static func checkSquarePhotos() async throws {
        let corners: [(CGFloat, CGFloat, CIColor, [UInt8])] = [
            (0, 0, .red, [255, 0, 0]), (160, 0, .green, [0, 255, 0]),
            (0, 160, .blue, [0, 0, 255]), (160, 160, .white, [255, 255, 255])
        ]
        let context = CIContext()
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        var formats = Set<String>()
        for (width, height, sensor) in [(256, 192, CGImagePropertyOrientation.up), (192, 256, .up),
                                        (192, 256, .left), (192, 192, .up)] {
            var preview = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
            for (x, y, color, _) in corners {
                let box = CGRect(x: x + CGFloat(width - 192) / 2, y: y + CGFloat(height - 192) / 2,
                                 width: 32, height: 32)
                preview = CIImage(color: color).cropped(to: box).composited(over: preview)
            }
            let orientation: CGImagePropertyOrientation = sensor == .left ? .right : .up
            for heic in [false, true] {
                guard let data = SquarePhoto.encode(preview.oriented(sensor), orientation: orientation, preferHEIC: heic),
                      let output = CIImage(data: data, options: [.applyOrientationProperty: true]),
                      output.extent.size == CGSize(width: 192, height: 192)
                else { throw Failure.framing }
                formats.insert(try await PageReader.format(of: data))
                for (x, y, _, expected) in corners {
                    var pixel = [UInt8](repeating: 0, count: 4)
                    context.render(output, toBitmap: &pixel, rowBytes: 4,
                                   bounds: CGRect(x: x + 16, y: y + 16, width: 1, height: 1),
                                   format: .RGBA8, colorSpace: colorSpace)
                    guard zip(pixel, expected).allSatisfy({ abs(Int($0) - Int($1)) < 20 }) else {
                        throw Failure.orientation
                    }
                }
            }
        }
        print("Square center crops preserved the four viewfinder corners in \(formats.sorted()).")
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
