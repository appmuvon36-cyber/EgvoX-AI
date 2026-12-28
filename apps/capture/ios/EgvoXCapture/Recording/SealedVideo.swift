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

/// The live camera picture, upright on the screen. Nothing is saved from it.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class Surface: UIView {
        private var rotation: AVCaptureDevice.RotationCoordinator?
        private var observation: NSKeyValueObservation?

        override static var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

        func show(_ session: AVCaptureSession) {
            guard let preview = layer as? AVCaptureVideoPreviewLayer else { return }
            preview.session = session
            preview.videoGravity = .resizeAspect
            guard let camera = (session.inputs.first as? AVCaptureDeviceInput)?.device else { return }
            let rotation = AVCaptureDevice.RotationCoordinator(device: camera, previewLayer: preview)
            self.rotation = rotation
            turn()
            observation = rotation.observe(\.videoRotationAngleForHorizonLevelPreview) { [weak self] _, _ in
                Task { @MainActor in self?.turn() }
            }
        }

        private func turn() {
            guard let angle = rotation?.videoRotationAngleForHorizonLevelPreview,
                  let connection = (layer as? AVCaptureVideoPreviewLayer)?.connection, connection.isVideoRotationAngleSupported(angle) else { return }
            connection.videoRotationAngle = angle
        }
    }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.show(session)
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {}
}
