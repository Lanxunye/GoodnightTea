import SwiftUI
import ImageIO
import UniformTypeIdentifiers

package enum CoverChange: Sendable {
    case keep, remove, replace(Data)
}

enum CoverCodec {
    static func thumbnail(_ input: CGImageSource?, size: Int) throws -> CGImage {
        guard let input, let image = CGImageSourceCreateThumbnailAtIndex(input, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: size,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary) else { throw AudioLibraryError.unsupportedFormat }
        return image
    }

    // Re-encode pixels only. Exclude the original EXIF and location metadata.
    static func jpeg(data: Data) throws -> Data {
        let image = try thumbnail(CGImageSourceCreateWithData(data as CFData, nil), size: 1280)
        let output = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw AudioLibraryError.unsupportedFormat }
        CGImageDestinationAddImage(writer, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { throw AudioLibraryError.unsupportedFormat }
        return output as Data
    }
}

package struct LocalCover: View {
    let url: URL
    let size: Int
    @State private var image: CGImage?
    package init(url: URL, size: Int) { self.url = url; self.size = size }

    package var body: some View {
        Color.clear.overlay {
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
            }
        }.clipped().task(id: url) {
            image = nil
            let result = await Task.detached(priority: .utility) { [url, size] in
                try? CoverCodec.thumbnail(CGImageSourceCreateWithURL(url as CFURL, nil), size: size)
            }.value
            if !Task.isCancelled { image = result }
        }
    }
}
