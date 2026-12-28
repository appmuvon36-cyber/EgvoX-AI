import Foundation
import XCTest
@testable import CaptureCore

/// Cooldowns, limits and sentences here are synthetic and no recommendation (OD-C1). The vectors are shared with Android.
final class PromptTests: XCTestCase {
    private typealias Object = [String: Any]

    private func document(_ value: Any?) throws -> JSONValue { try CanonicalJSON.parse(Fixture.canonical(XCTUnwrap(value))) }

    private func terms(voice: Bool = true, _ change: (inout Object) -> Void = { _ in }) throws -> PromptTerms? {
        let file = try DetectionTests.vectors("prompt-resolver")
        guard case .object(let catalog) = try document(file["catalog"]) else { throw CocoaError(.coderInvalidValue) }
        var guidance: Object = ["voice_enabled": voice, "prompt_catalog_version_id": NSNull(), "evaluation_report_id": NSNull(), "prompts_in_audio_track": false]
        guidance.merge(file["guidance"] as! Object) { $1 }
        change(&guidance)
        return PromptTerms(try PromptRules(document(guidance)), try PromptCatalog(catalog), recordsAudio: false)
    }

    func testResolverVectors() throws {
        for vector in try XCTUnwrap(DetectionTests.vectors("prompt-resolver")["vectors"] as? [Object]) {
            let name = vector["name"] as! String, voice = vector["voice"] as! Bool
            var resolver = PromptResolver(try XCTUnwrap(terms()))
            for step in vector["steps"] as! [Object] {
                let time = step["at_ms"] as! Int
                let needs = (step["needs"] as! [Object]).map {
                    Need(Prompt.Trigger(rawValue: $0["trigger"] as! String)!, subject: $0["object_key"] as? String, isActive: $0["active"] as! Bool)
                }
                let events = resolver.update(needs, at: time, speechFinished: step["speech_finished"] as! Bool) { _ in voice }.map { outcome -> [String: String] in
                    switch outcome {
                    case .shown(let prompt, _): ["type": "prompt_shown", "prompt_key": prompt.key]
                    case .suppressed(let prompt, let cause): ["type": "prompt_suppressed", "prompt_key": prompt.key, "cause": cause.rawValue]
                    }
                }
                XCTAssertEqual(events, (step["events"] as! [Object]).map { $0.compactMapValues { $0 as? String } }, "\(name) at \(time)")
                XCTAssertEqual(resolver.speaking?.key, step["speaking"] as? String, "\(name) at \(time)")
                XCTAssertEqual(resolver.waiting?.key, step["waiting"] as? String, "\(name) at \(time)")
            }
        }
    }

    func testChannelVectors() throws {
        for vector in try XCTUnwrap(DetectionTests.vectors("prompt-resolver")["channels"] as? [Object]) {
            func flag(_ name: String) -> Bool { vector[name] as! Bool }
            let file = try DetectionTests.vectors("prompt-resolver")
            var catalog = file["catalog"] as! Object, guidance = file["guidance"] as! Object
            var prompt = (catalog["prompts"] as! [Object])[0]
            prompt["channels"] = (vector["prompt"] as! Object).merging(["visual": true]) { $1 }
            catalog["prompts"] = [prompt]
            guidance.merge(["voice_enabled": flag("voice_enabled"), "prompts_in_audio_track": flag("prompts_in_audio_track"),
                            "prompt_catalog_version_id": NSNull(), "evaluation_report_id": NSNull()]) { $1 }
            guard case .object(let parsed) = try document(catalog) else { return XCTFail() }
            var prompting = Prompting(try XCTUnwrap(PromptTerms(PromptRules(document(guidance)), PromptCatalog(parsed), recordsAudio: flag("has_audio"))))
            let events = prompting.update([Need(.objectMissing)], at: 0, speak: { _ in !flag("user_voice_on") ? .silent : flag("voice_installed") ? .started : .noVoice }, show: { _ in })
            guard case .promptShown(_, _, let channels)? = events.last else { return XCTFail("\(events)") }
            XCTAssertEqual(channels.map(\.rawValue), vector["expect"] as? [String], vector["name"] as! String)
        }
    }

    func testAMissingVoiceIsLoggedOncePerRecording() throws {
        var prompting = Prompting(try XCTUnwrap(terms()))
        func missing(_ time: Int) -> Int {
            prompting.update([Need(.objectMissing)], at: time, speak: { _ in .noVoice }, show: { _ in }).count { $0 == .guidanceDegraded(.voiceUnavailable) }
        }
        XCTAssertEqual(missing(0), 1)
        XCTAssertEqual(prompting.shown?.isSpoken, false)
        XCTAssertEqual(missing(5000), 0)
        _ = prompting.update([Need(.storageLow)], at: 20_000, speak: { _ in .started }, show: { _ in })
        XCTAssertNil(prompting.shown, "The recorder shows its own message")
    }

    func testUndecidedCooldownsTurnPromptsOff() throws {
        XCTAssertNotNil(try terms())
        XCTAssertNil(try terms { $0["global_cooldown_ms"] = ["owner_decision": "OD-C1"] })
        XCTAssertNil(try terms { $0["cooldowns_ms"] = ["hands": 4000] })
        XCTAssertNil(PromptTerms(try Fixture.profile(), nil))
    }

    // MARK: Picture checks

    private static var luma: Object { ["pixels_permille": 500, "onset_ms": 500, "clear_ms": 300] }

    private func rules(_ change: (inout Object) -> Void = { _ in }) throws -> QualityRules? {
        var quality: Object = [
            "enabled": true, "evaluation_report_id": "00000000-0000-4000-8000-000000000052", "sample_hz": 10, "max_result_gap_ms": 500,
            "too_dark": Self.luma.merging(["luma_max": 20]) { $1 }, "too_bright": NSNull(),
            "camera_unstable": ["speed_mrad_s": 1000, "window_ms": 200, "onset_ms": 500, "clear_ms": 300],
        ]
        change(&quality)
        return try QualityRules(document(quality))
    }

    func testPictureChecksNeedEveryDecision() throws {
        XCTAssertEqual(try rules()?.needsPicture, true)
        XCTAssertNil(try rules { $0["enabled"] = false })
        XCTAssertThrowsError(try rules { $0["sample_hz"] = ["owner_decision": "OD-C1"] })
        XCTAssertThrowsError(try rules { $0["too_dark"] = Self.luma.merging(["luma_max": 256]) { $1 } })
        XCTAssertThrowsError(try rules { $0["evaluation_report_id"] = NSNull() })
    }

    func testLumaVectors() throws {
        let file = try DetectionTests.vectors("image-quality")
        for pair in file["video_to_full_range"] as! [[Int]] { XCTAssertEqual(LumaCount.fullRange(pair[0]), pair[1]) }
        for vector in file["luma"] as! [Object] {
            let limit = vector["limit"] as! [String: Int], name = vector["name"] as! String
            let count = (vector["plane"] as! [Int]).map(UInt8.init).withUnsafeBytes {
                LumaCount($0, width: vector["width"] as! Int, height: vector["height"] as! Int, stride: vector["stride"] as! Int, isVideoRange: vector["range"] as! String == "video")
            }
            let rule = QualityRules.Luma(limit: limit["luma_max"] ?? limit["luma_min"]!, permille: limit["pixels_permille"]!)
            XCTAssertEqual(limit["luma_max"] == nil ? count.isTooBright(rule) : count.isTooDark(rule), vector["bad"] as? Bool, name)
        }
    }

    func testGyroscopeVectors() throws {
        for vector in try DetectionTests.vectors("image-quality")["gyroscope"] as! [Object] {
            var window = TurningWindow(.init(speed: vector["speed_mrad_s"] as! Int, windowMS: vector["window_ms"] as! Int))
            func time(_ value: Any?) -> Int64 { Int64(value as! Int) * 1_000_000 }
            for sample in vector["samples"] as! [Object] { window.add(time(sample["at_ms"]), (sample["xyz"] as! [Int]).map(Int64.init)) }
            XCTAssertEqual(window.isUnstable(at: time(vector["at_ms"])), vector["bad"] as? Bool, vector["name"] as! String)
        }
    }

    func testWarningVectors() throws {
        let file = try DetectionTests.vectors("image-quality"), limits = file["limits"] as! [String: Int]
        let rules = try XCTUnwrap(rules {
            $0["max_result_gap_ms"] = limits["max_result_gap_ms"]
            $0["too_dark"] = ["luma_max": 20, "pixels_permille": 500, "onset_ms": limits["onset_ms"]!, "clear_ms": limits["clear_ms"]!]
        })
        for vector in file["warnings"] as! [Object] {
            var watch = QualityWatch(rules, startMS: 0)
            for step in vector["steps"] as! [Object] {
                let time = step["at_ms"] as! Int, name = "\(vector["name"]!) at \(time)"
                var event: RecordingEvent.Kind?
                switch step["input"] as! String {
                case "segment_started": watch = QualityWatch(rules, startMS: time)
                case "unavailable": event = watch.next(.tooDark, nil, at: time)
                case let input: event = watch.next(.tooDark, input == "bad", at: time)
                }
                XCTAssertEqual(watch.state(.tooDark)?.rawValue, step["state"] as? String, name)
                let expected = step["event"] as? Object
                switch event {
                case .qualityWarning(.tooDark): XCTAssertEqual(expected?["type"] as? String, "quality_warning", name)
                case .qualityRecovered(.tooDark, let warning): XCTAssertEqual(expected?["warning_ms"] as? Int, warning, name)
                default: XCTAssertNil(expected, name)
                }
            }
        }
    }

    func testAWarningWithoutNewResultsAsksForNothing() throws {
        var watch = QualityWatch(try XCTUnwrap(rules()), startMS: 0)
        let dark = [UInt8](repeating: 0, count: 64).withUnsafeBytes { LumaCount($0, width: 8, height: 8, stride: 8, isVideoRange: false) }
        XCTAssertTrue(watch.takes(1_000_000_000))
        XCTAssertFalse(watch.takes(1_050_000_000))
        XCTAssertEqual(watch.check(1_000_000_000, luma: dark, zero: 1_000_000_000), [])
        XCTAssertEqual(watch.check(1_500_000_000, luma: dark, zero: 1_000_000_000), [.qualityWarning(.tooDark)])
        XCTAssertEqual(watch.needs(at: 600), [Need(.tooDark)])
        XCTAssertEqual(watch.needs(at: 1001), [Need(.tooDark, isActive: false)])
    }
}
