import AVFoundation
import CaptureCore
import VideoToolbox

/// Hardware video encoding, one encoder for each uninterrupted run. Frames come out in the order in which they went in.
final class VideoEncoder {
    struct Failure: Error { let status: OSStatus }

    private let session: VTCompressionSession
    private let codec: DeviceRegistration.VideoMode.Codec
    private let output: @Sendable (Result<EncodedFrame, any Error>, _ time: Int64) -> Void

    /// - Parameter output: called on a thread of the encoder. `Failure` with status 0 means that the encoder skipped the frame.
    init(codec: DeviceRegistration.VideoMode.Codec, image: CVPixelBuffer, fps: Int, settings: [String: Any],
         output: @escaping @Sendable (Result<EncodedFrame, any Error>, _ time: Int64) -> Void) throws {
        var created: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: nil, width: Int32(CVPixelBufferGetWidth(image)), height: Int32(CVPixelBufferGetHeight(image)),
            codecType: codec == .hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264, encoderSpecification: nil, imageBufferAttributes: nil,
            compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &created)
        guard status == noErr, let created else { throw Failure(status: status) }
        session = created
        self.codec = codec
        self.output = output
        // Settings that this encoder does not know are skipped; the three below are required.
        for (key, value) in settings { VTSessionSetProperty(session, key: key as CFString, value: value as CFTypeRef) }
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: fps as CFNumber)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        let order = VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        guard order == noErr else {
            VTCompressionSessionInvalidate(session)
            throw Failure(status: order)
        }
    }

    deinit { VTCompressionSessionInvalidate(session) }

    func encode(_ image: CVPixelBuffer, time: Int64, exposureUS: Int64?) throws {
        let status = VTCompressionSessionEncodeFrame(
            session, imageBuffer: image, presentationTimeStamp: CMTime(value: time, timescale: 1_000_000_000), duration: .invalid,
            frameProperties: nil, infoFlagsOut: nil
        ) { [codec, output] status, _, buffer in
            guard status == noErr, let buffer, let frame = Self.frame(buffer, codec, time, exposureUS) else {
                return output(.failure(Failure(status: status)), time)
            }
            output(.success(frame), time)
        }
        guard status == noErr else { throw Failure(status: status) }
    }

    /// Returns when every frame has come out.
    func finish() { VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid) }

    private static func frame(_ buffer: CMSampleBuffer, _ codec: DeviceRegistration.VideoMode.Codec, _ time: Int64, _ exposureUS: Int64?) -> EncodedFrame? {
        guard let description = CMSampleBufferGetFormatDescription(buffer), let block = CMSampleBufferGetDataBuffer(buffer),
              let atoms = CMFormatDescriptionGetExtension(description, extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any],
              let configuration = atoms[codec == .hevc ? "hvcC" : "avcC"] as? Data else { return nil }
        let length = CMBlockBufferGetDataLength(block)
        var data = Data(count: length)
        let status = data.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!) }
        guard length > 0, status == noErr else { return nil }
        let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[String: Any]]
        let depends = attachments?.first?[kCMSampleAttachmentKey_NotSync as String] as? Bool ?? false
        let size = CMVideoFormatDescriptionGetDimensions(description)
        return EncodedFrame(data: data, time: time, exposureUS: exposureUS, isKey: !depends,
                            format: VideoFormat(codec: codec, width: Int(size.width), height: Int(size.height), configuration: configuration))
    }
}
