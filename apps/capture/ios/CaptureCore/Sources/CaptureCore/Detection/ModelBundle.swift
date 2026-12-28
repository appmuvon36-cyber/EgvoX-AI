import Foundation

public enum Accelerator: String, Codable, Sendable { case cpu, gpu, npu, neuralEngine = "neural_engine" }

/// One on-device model of a signed bundle (model-bundle-manifest.schema.json).
public struct DetectionModel: Equatable, Sendable {
    public enum Role: String, Codable, CaseIterable, Sendable { case objects, hands }
    enum Platform: String, Sendable { case android, ios }
    enum Resize: String, Sendable { case stretch, letterbox }

    public struct File: Equatable, Sendable {
        public let name: String
        public let format: String
        public let sha256: String
        public let size: Int
    }

    let versionID: UUID
    let role: Role
    let platform: Platform
    let runtime: String
    let minRuntimeVersion: String
    let minOS: Int
    /// Those that were evaluated, best first.
    let accelerators: [Accelerator]
    let files: [File]
    let inputWidth: Int
    let inputHeight: Int
    let resize: Resize
    let decoder: String
    /// Object keys by the column of the scores.
    let classes: [Int: String]
}

extension DetectionModel {
    private static let maxFileBytes: Int64 = 268_435_456

    init(_ value: JSONValue) throws {
        let model = try DocumentReader(value, fields: [
            "model_version_id", "role", "platform", "runtime", "files", "input", "decoder", "classes", "evaluation_report_id",
        ])
        versionID = try model.uuid("model_version_id")
        role = try model.choice("role")
        platform = try model.choice("platform")
        decoder = try model.string("decoder")
        _ = try model.uuid("evaluation_report_id")

        let runtime = try DocumentReader(model.value("runtime"), fields: ["name", "min_version", "min_os", "accelerators"])
        self.runtime = try runtime.string("name")
        minRuntimeVersion = try runtime.string("min_version")
        minOS = try runtime.positive("min_os")
        accelerators = try runtime.choices("accelerators")

        let input = try DocumentReader(model.value("input"), fields: [
            "width", "height", "tensor", "layout", "channels", "resize", "pad_value", "mean_micro", "std_micro",
        ])
        inputWidth = try input.positive("width", max: 4096)
        inputHeight = try input.positive("height", max: 4096)
        resize = try input.choice("resize")

        files = try model.array("files").map { value in
            let file = try DocumentReader(value, fields: ["name", "format", "sha256", "size_bytes"])
            let hash = try file.string("sha256")
            // The hash becomes a file name.
            guard hash.utf8.count == 64, hash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
                throw DocumentReader.Invalid(field: "sha256")
            }
            return File(name: try file.string("name"), format: try file.string("format"), sha256: hash,
                        size: try file.positive("size_bytes", max: Self.maxFileBytes))
        }
        var classes: [Int: String] = [:]
        for value in try model.array("classes") {
            let entry = try DocumentReader(value, fields: ["index", "key"])
            guard classes.updateValue(try entry.string("key"), forKey: try entry.nonNegative("index", max: 9999)) == nil else {
                throw DocumentReader.Invalid(field: "index")
            }
        }
        guard !files.isEmpty, !classes.isEmpty else { throw DocumentReader.Invalid(field: "files") }
        self.classes = classes
    }
}

/// What this phone and this build of the app can run.
public struct ModelDevice: Sendable {
    let platform: DetectionModel.Platform
    let os: Int
    /// Name to version. Empty until an evaluated runtime is part of the app, which keeps every model unusable.
    let runtimes: [String: String]
    let decoders: Set<String>
    let accelerators: Set<Accelerator>

    public static func iOS(_ version: Int, runtimes: [String: String] = [:], decoders: Set<String> = [], accelerators: Set<Accelerator> = []) -> ModelDevice {
        ModelDevice(platform: .ios, os: version, runtimes: runtimes, decoders: decoders, accelerators: accelerators)
    }
}

public struct UsableModel: Equatable, Sendable {
    let model: DetectionModel
    let accelerator: Accelerator
}

/// The models of one detection release. Its signature was checked before it is read.
public struct ModelBundle: Equatable, Sendable {
    let versionID: UUID
    let models: [DetectionModel]
}

extension ModelBundle {
    init(_ document: [String: JSONValue]) throws {
        let root = try DocumentReader(.object(document), fields: ["schema_version", "artifact_type", "bundle_version_id", "bundle_key", "version", "models"])
        guard try root.string("schema_version") == DocumentReader.schemaVersion else { throw DocumentReader.Invalid(field: "schema_version") }
        versionID = try root.uuid("bundle_version_id")
        _ = try root.string("bundle_key")
        _ = try root.positive("version")
        models = try root.array("models").map(DetectionModel.init)
        guard !models.isEmpty, Set(models.map { "\($0.platform)/\($0.role)" }).count == models.count else { throw DocumentReader.Invalid(field: "models") }
    }

    /// Rules 2 to 5 of MODEL_BUNDLE.md §2. Nil means no detection for this role; recording is not affected.
    func usable(_ role: DetectionModel.Role, on device: ModelDevice, revoked: Set<UUID>) -> UsableModel? {
        guard let model = models.first(where: { $0.role == role && $0.platform == device.platform }),
              let runtime = device.runtimes[model.runtime], !revoked.contains(versionID), !revoked.contains(model.versionID),
              device.os >= model.minOS, Self.isAtLeast(runtime, model.minRuntimeVersion), device.decoders.contains(model.decoder),
              let accelerator = model.accelerators.first(where: device.accelerators.contains) else { return nil }
        return UsableModel(model: model, accelerator: accelerator)
    }

    /// Number by number; a missing part is 0.
    private static func isAtLeast(_ version: String, _ minimum: String) -> Bool {
        let (version, minimum) = (parts(version), parts(minimum))
        for index in 0..<max(version.count, minimum.count) {
            let (left, right) = (index < version.count ? version[index] : 0, index < minimum.count ? minimum[index] : 0)
            if left != right { return left > right }
        }
        return true
    }

    private static func parts(_ version: String) -> [Int] { version.split(separator: ".").map { Int($0) ?? 0 } }
}

/// Output format `boxes_scores_v1` of MODEL_BUNDLE.md §5: N boxes of the model input, and N rows with one score per class.
public enum BoxesScoresV1 {
    public static let name = "boxes_scores_v1"
    struct WrongShape: Error {}

    /// The best class of each box. Width and height are those of the upright frame that was sampled.
    static func decode(boxes: [Float], scores: [Float], model: DetectionModel, width: Int, height: Int) throws -> [DetectedObject] {
        let count = boxes.count / 4
        guard count > 0 else { return [] }
        guard boxes.count % 4 == 0, scores.count % count == 0 else { throw WrongShape() }
        let columns = scores.count / count
        let picture = picture(model, width, height)
        return (0..<count).compactMap { row in
            let known = model.classes.filter { $0.key < columns }
            guard let best = known.max(by: { scores[row * columns + $0.key] < scores[row * columns + $1.key] }) else { return nil }
            func along(_ index: Int, _ from: Double, _ to: Double) -> Double { min(1, max(0, (Double(boxes[row * 4 + index]) - from) / (to - from))) }
            let box = DetectionBox(left: along(0, picture.left, picture.right), top: along(1, picture.top, picture.bottom),
                                   right: along(2, picture.left, picture.right), bottom: along(3, picture.top, picture.bottom))
            return DetectedObject(key: best.value, score: Double(scores[row * columns + best.key]), box: box)
        }
    }

    /// The part of the model input that shows the frame; the rest is padding.
    private static func picture(_ model: DetectionModel, _ width: Int, _ height: Int) -> DetectionBox {
        guard model.resize == .letterbox else { return DetectionBox(left: 0, top: 0, right: 1, bottom: 1) }
        let (across, down) = (Double(model.inputWidth) / Double(width), Double(model.inputHeight) / Double(height))
        let scale = min(across, down)
        let x = (1 - scale / across) / 2, y = (1 - scale / down) / 2
        return DetectionBox(left: x, top: y, right: 1 - x, bottom: 1 - y)
    }
}
