import Foundation
import ImageIO
import UniformTypeIdentifiers
import JxlCoder

/// Re-encodes stored pictures as JPEG XL to save disk space.
///
/// JPEG files are recompressed without loss: the original JPEG can be rebuilt
/// bit for bit from the JPEG XL file. Other pictures are encoded at a quality
/// that is visually indistinguishable from the original.
public enum ImageCompressor {
    public static let preferenceKey = "compressImagesAsJXL"

    /// On unless turned off in Settings.
    public static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: preferenceKey) as? Bool ?? true
    }

    public static let fileExtension = "jxl"

    /// Long side of the preview kept for a picture that can be downloaded again.
    /// Enough for boards on a Retina screen; zooming further fetches the original.
    public static let previewSide = 2048

    public static let previewPreferenceKey = "keepPreviewsOfWebPictures"

    /// On unless turned off in Settings.
    public static var keepsPreviews: Bool {
        UserDefaults.standard.object(forKey: previewPreferenceKey) as? Bool ?? true
    }
    static let jxlIdentifier = "public.jpeg-xl"

    /// 0...100. 90 is about a butteraugli distance of 1, "visually lossless".
    static let quality = 90
    /// A result is kept only when it is at least this much smaller.
    static let keepRatio = 0.95

    /// Formats that are already compact, or that hold several frames, are left alone.
    static let skipped: Set<String> = [jxlIdentifier, UTType.heic.identifier, UTType.heif.identifier,
                                       "public.avif", UTType.gif.identifier, UTType.svg.identifier, UTType.pdf.identifier]

    /// The JPEG XL encoding of `data`, or nil when it isn't an image worth converting,
    /// when the result is no smaller, or when macOS couldn't read the result back.
    ///
    /// With `maxSide`, a larger picture is scaled down to fit: a preview, kept when
    /// the full picture can be downloaded again.
    public static func compress(_ data: Data, maxSide: Int? = nil) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) as String?,
              UTType(type)?.conforms(to: .image) == true,
              CGImageSourceGetCount(source) == 1,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return nil }
        let orientation = props[kCGImagePropertyOrientation] as? Int ?? 1
        let hasAlpha = props[kCGImagePropertyHasAlpha] as? Bool ?? false

        let longSide = max(props[kCGImagePropertyPixelWidth] as? Int ?? 0, props[kCGImagePropertyPixelHeight] as? Int ?? 0)
        guard longSide > 0 else { return nil }
        let target = min(longSide, maxSide ?? longSide)
        // Compact formats are only worth re-encoding when they are also scaled down.
        if skipped.contains(type), target == longSide { return nil }

        var encoded: Data?
        if type == UTType.jpeg.identifier, orientation == 1, target == longSide {
            encoded = try? JXLCoder.transcode(jpegData: data, effort: .medium)
        }
        if encoded == nil {
            // Rotation is applied to the pixels, since the JPEG XL file carries no EXIF.
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceCreateThumbnailWithTransform: true,
                      kCGImageSourceThumbnailMaxPixelSize: target,
                  ] as CFDictionary)
            else { return nil }
            encoded = try? JXLCoder.encode(cgImage: image, colorSpace: hasAlpha ? .rgba : .rgb,
                                           compressionOption: .lossy, effort: .medium, quality: quality)
        }
        guard let encoded, Double(encoded.count) < Double(data.count) * keepRatio,
              readable(encoded) else { return nil }
        return encoded
    }

    /// The app draws pictures through ImageIO, so a file it can't decode is no use.
    static func readable(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == jxlIdentifier,
              CGImageSourceCreateImageAtIndex(source, 0, nil) != nil else { return false }
        return true
    }
}
