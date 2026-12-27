import Foundation
import ImageIO
#if canImport(UIKit)
import UIKit
#endif
import Vision

enum PageReader {
    static func format(of data: Data) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let format = supportedExtension(for: source),
                  Self.scaled(source, pixels: 48) != nil else { throw ArchiveError.unsupportedImage }
            return format
        }.value
    }

    static func supportedExtension(for source: CGImageSource) -> String? {
        guard CGImageSourceGetCount(source) > 0,
              let type = CGImageSourceGetType(source) as String? else { return nil }
        switch type {
        case "public.jpeg": return "jpg"
        case "public.heic": return "heic"
        case "public.heif": return "heif"
        case "public.png": return "png"
        case "public.tiff": return "tiff"
        case "public.avif": return "avif"
        case "com.compuserve.gif": return "gif"
        case "org.webmproject.webp": return "webp"
        default: return nil
        }
    }

    private static func scaled(_ source: CGImageSource, pixels: Int) -> CGImage? {
        let parameters: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, parameters as CFDictionary)
    }

    #if canImport(UIKit)
    static func thumbnail(_ url: URL, pixels: Int) async -> UIImage? {
        await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = scaled(source, pixels: pixels) else { return nil }
            return UIImage(cgImage: image)
        }.value
    }

    #endif

    private static func recognize(_ handler: VNImageRequestHandler) throws -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["ja-JP", "en-US"]
        // Never autocorrect model numbers and reference codes.
        request.usesLanguageCorrection = false
        try handler.perform([request])
        return request
    }

    static func albumText(_ data: Data) async throws -> String {
        try await Task.detached(priority: .utility) {
            let request = try recognize(VNImageRequestHandler(data: data, options: [:]))
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        }.value
    }

    static func read(_ page: CapturePage, at url: URL) async throws -> PageReading {
        try await Task.detached(priority: .utility) {
            try autoreleasepool {
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let image = scaled(source, pixels: 3600) else { throw ArchiveError.unsupportedImage }
                let handler = VNImageRequestHandler(cgImage: image, options: [:])
                let request = try recognize(handler)
                var regions = [TextRegion]()
                let lines = (request.results ?? []).compactMap { observation -> ArchiveText.Line? in
                    guard let best = observation.topCandidates(1).first else { return nil }
                    regions.append(region(best, in: observation.boundingBox))
                    return (best.string, best.confidence, observation.boundingBox)
                }
                let dates = ArchiveText.recognizedDates(in: lines, takenAt: page.createdAt, calendar: ArchiveText.calendar)
                var tags: [String] = []
                if lines.isEmpty {
                    let classify = VNClassifyImageRequest()
                    try? handler.perform([classify])
                    for hit in (classify.results ?? []).prefix(3) where hit.confidence > 0.85 {
                        if let name = objectHints[hit.identifier] { tags.append(name) }
                    }
                }
                return PageReading(text: lines.map(\.text).joined(separator: "\n"), tags: tags, dates: dates,
                                   regions: regions)
            }
        }.value
    }

    private static func region(_ text: VNRecognizedText, in bounds: CGRect) -> TextRegion {
        func upright(_ box: CGRect) -> CGRect {
            CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
        }
        var region = TextRegion(bounds: upright(bounds))
        let value = text.string
        for digits in value.split(whereSeparator: { !$0.isNumber }) where digits.count > 1 && digits.count < value.count {
            if let box = try? text.boundingBox(for: digits.startIndex..<digits.endIndex) {
                region.numbers.append(.init(start: value.distance(from: value.startIndex, to: digits.startIndex),
                                            length: digits.count, bounds: upright(box.boundingBox)))
            }
        }
        return region
    }

    // Closed vocabulary for finding objects, never used for dates, disposal or alerts.
    private static let objectHints = [
        "key": "鍵", "wallet": "財布", "umbrella": "傘", "box": "箱", "book": "本",
        "bottle": "ボトル", "bag": "かばん", "remote_control": "リモコン", "bicycle": "自転車",
        "backpack": "リュック", "shelf": "棚", "clock": "時計", "watch": "腕時計", "shoe": "靴",
        "headphones": "ヘッドホン", "sunglasses": "サングラス", "camera": "カメラ"
    ]
}
