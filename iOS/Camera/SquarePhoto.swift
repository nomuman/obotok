import CoreImage
import Foundation
import ImageIO

enum SquarePhoto {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    static func encode(_ image: CIImage, orientation: CGImagePropertyOrientation, preferHEIC: Bool) -> Data? {
        let upright = image.oriented(orientation)
        let bounds = upright.extent
        let side = min(bounds.width, bounds.height)
        guard !bounds.isInfinite, side > 0 else { return nil }
        let frame = CGRect(x: floor(bounds.midX - side / 2), y: floor(bounds.midY - side / 2),
                           width: side, height: side)
        let square = upright.cropped(to: frame).settingProperties([:])
        let colorSpace = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        let options = [quality: 0.94]
        if preferHEIC, let data = context.heifRepresentation(of: square, format: .RGBA8, colorSpace: colorSpace,
                                                           options: options) {
            return data
        }
        return context.jpegRepresentation(of: square, colorSpace: colorSpace, options: options)
    }
}
