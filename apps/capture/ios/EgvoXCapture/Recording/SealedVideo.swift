import AVFoundation
import CaptureCore
import SwiftUI
import UniformTypeIdentifiers

/// Plays an encrypted recording. The player asks for parts of the file and gets them decrypted in memory.
final class SealedVideo: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "capture.playback", qos: .userInitiated)
    private let file: SealedFile

    init(files: RecordingFiles) throws { file = try files.openVideo() }

    /// The asset does not keep its delegate alive; the caller has to.
    func asset() -> AVURLAsset {
        let asset = AVURLAsset(url: URL(string: "egvox-recording://local/video.mp4")!)
        asset.resourceLoader.setDelegate(self, queue: queue)
        return asset
    }

    func resourceLoader(_ loader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        if let information = request.contentInformationRequest {
            information.contentType = UTType.mpeg4Movie.identifier
            information.contentLength = Int64(file.size)
            information.isByteRangeAccessSupported = true
        }
        do {
            if let data = request.dataRequest {
                var position = Int(data.currentOffset)
                let end = data.requestsAllDataToEndOfResource ? file.size : min(file.size, Int(data.requestedOffset) + data.requestedLength)
                while position < end, !request.isCancelled {
                    let part = try file.read(position, count: min(1_048_576, end - position))
                    data.respond(with: part)
                    position += part.count
                }
            }
            request.finishLoading()
        } catch { request.finishLoading(with: error) }
        return true
    }
}

/// A player surface without controls of its own.
struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer

    final class Surface: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
    }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        (view.layer as? AVPlayerLayer)?.player = player
        return view
    }

    func updateUIView(_ view: Surface, context: Context) { (view.layer as? AVPlayerLayer)?.player = player }
}

/// The live camera picture. Nothing is saved from it.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class Surface: UIView {
        override static var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        let layer = view.layer as? AVCaptureVideoPreviewLayer
        layer?.session = session
        layer?.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {}
}
