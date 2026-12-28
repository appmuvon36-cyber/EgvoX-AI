import CaptureCore
import CoreVideo
import VideoToolbox

/// Measures the brightness of a frame on a small copy of the whole picture, which stays in memory (IMAGE_QUALITY.md §2).
final class LightMeter {
    private static let longSide = 640

    private var session: VTPixelTransferSession?
    private var copy: CVPixelBuffer?

    /// Nil when the picture is not 8-bit or cannot be scaled.
    func measure(_ image: CVPixelBuffer) -> LumaCount? {
        let format = CVPixelBufferGetPixelFormatType(image)
        guard [kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange].contains(format),
              let small = scaled(image, format) else { return nil }
        CVPixelBufferLockBaseAddress(small, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(small, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(small, 0) else { return nil }
        let width = CVPixelBufferGetWidthOfPlane(small, 0), height = CVPixelBufferGetHeightOfPlane(small, 0)
        let rowBytes = CVPixelBufferGetBytesPerRowOfPlane(small, 0)
        return LumaCount(UnsafeRawBufferPointer(start: base, count: rowBytes * height), width: width, height: height, stride: rowBytes,
                         isVideoRange: format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
    }

    private func scaled(_ image: CVPixelBuffer, _ format: OSType) -> CVPixelBuffer? {
        let width = CVPixelBufferGetWidth(image), height = CVPixelBufferGetHeight(image), long = max(width, height)
        if long <= Self.longSide { return image }
        // Even, because the colour planes have half the size.
        func side(_ length: Int) -> Int { max(2, (length * Self.longSide / long + 1) / 2 * 2) }
        if session == nil { VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &session) }
        if copy.map({ CVPixelBufferGetWidth($0) != side(width) || CVPixelBufferGetHeight($0) != side(height) || CVPixelBufferGetPixelFormatType($0) != format }) ?? true {
            copy = nil
            CVPixelBufferCreate(nil, side(width), side(height), format, [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &copy)
        }
        guard let session, let copy, VTPixelTransferSessionTransferImage(session, from: image, to: copy) == noErr else { return nil }
        return copy
    }
}
