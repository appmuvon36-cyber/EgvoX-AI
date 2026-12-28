# On-device model bundles (contract version 1.0, phase C6)

Detection on the phone is advisory and never decides acceptance (FR-C-44). It stays disabled until OD-C1 gives measured
thresholds. This contract does not select a model.

## 1. Documents

- The Capture Profile names one bundle: `detection.model_version_id` is the `bundle_version_id` of the manifest. The profile also holds
  every threshold.
- `model-bundle-manifest.schema.json` lists the models of that bundle for both platforms: at most one per platform and role.
- The manifest is signed like every other artefact (`CANONICAL_JSON_AND_SIGNING.md`), as type `model_bundle_manifest`.
- `Bundle.models` in the task bundle carries the envelope. The task bundle manifest pins it in `models` with `version_id` =
  `bundle_version_id` and the `sha256` of the envelope payload. Both lists have zero or one entry.

## 2. Which model the app may use

For each role, take the entry of this platform. It is usable only when all of these hold. Otherwise that role has no detection,
the app says so, and recording still works.

1. The envelope verifies, its hash equals the one in the task bundle manifest, and `bundle_version_id` equals the value in the profile.
2. Neither `bundle_version_id` nor `model_version_id` is revoked.
3. The operating system and runtime are at least `min_os` and `min_version`. Versions compare number by number; a missing part is 0.
   For Core ML the runtime version is the iOS version.
4. The app implements `decoder`.
5. The device has one of `accelerators`. The app takes the first one it has and never one that is not listed.
6. Every file has the given size and SHA-256. Check after download and again each time before the model is loaded.

`usable_models` in `test-vectors/model-bundle.json` covers rules 2 to 5; `envelope` covers the signature.

## 3. Download

- `GET /capture/model-files/{sha256}` returns a short-lived address. Ask again when it expires; never store or log it.
- Download before recording, never during it, and follow the profile's network rule. Stop when the size is exceeded.
- Files are stored by hash in private app storage, outside backups. A file with a wrong hash is deleted.
- `mlpackage_aar` is an Apple Archive of one `.mlpackage`. Refuse entries that are links or that leave the target folder. The app
  compiles it on the phone.

## 4. Revocation

- `GET /capture/model-revocations` returns the full list. The app calls it at start, when it returns to the foreground and before it prepares
  a recording. It stores the list and deletes the files of revoked models that no recording is using.
- The server also leaves a revoked bundle out of new task bundles and answers `410 model_revoked` for its files.
- A recording in progress finishes on the model it loaded and logs that version in `model_activated`.
- Offline, the last stored list applies until the task bundle manifest expires. The app never removes an entry by itself.
- A failed call changes nothing. It never makes a revoked model usable.

## 5. Input and decoders

The sampled frame is upright. `stretch` ignores the aspect ratio. `letterbox` keeps it, centres the image and fills the rest with
`pad_value`. Then normalize as the schema says. With `layout: "image"` the model takes an image and does its own normalization: the app
only resizes, and `mean_micro` and `std_micro` are informative.

| Decoder | Outputs |
|---|---|
| `boxes_scores_v1` | `boxes` float32 `[N, 4]` as x_min, y_min, x_max, y_max, from 0 to 1 of the model input; `scores` float32 `[N, C]` from 0 to 1, column = class `index`. Undo the letterbox before use. No suppression is needed: the model has done it |

A new output format is a new decoder name in this table, added with its own vectors when a model is selected. Existing names never
change meaning. An object counts as detected when its score × 1000 is at least `min_confidence_permille`.

## 6. Object coverage

One machine per required object, as in `CAPTURE_ENGINE_DESIGN.md` §3.2. `test-vectors/object-coverage.json` is the shared test for
both apps. These rules make it exact:

- Inputs: `segment_started`, `detected`, `absent`, `unavailable`. The last one means that the engine has declared the detector stale or stopped.
- A timer is the sum of the intervals between results of the same kind that follow each other. It starts at 0 with the first
  such result. The interval that contains `unavailable` does not count, and the time already counted stays.
- `searching` is true in GRACE from `grace_ms` on. It changes only the overlay.
- `object_recovered.missing_ms` is the time from the `object_missing` event to the `object_recovered` event.
- `segment_started` (start, or resume after a pause) returns to UNKNOWN and clears the timers, without an event.
- Prompt requests and cooldowns are C7.

## 7. Not decided here

| Open | Decided by |
|---|---|
| Thresholds, sampling rate, turning detection on | Owner, with results of the OD-C1 protocol |
| Model, runtime per platform, extra decoders, classes | Engine evaluation (C6), then registry entries |
| Hand requirement in the profile and hand events | Contract change in C6, with the engine design §11.3 |
