# EgvoX Capture JSON Schemas (contract version 1.0, phase C1)

| Schema | Content | Sent to the app |
|---|---|---|
| `capture-profile.schema.json` | Capture Profile while it is being authored | no |
| `capture-profile.published.schema.json` | The same profile when it may be signed | signed |
| `prompt-catalog.schema.json` | EN/ID guidance templates | signed |
| `qa-policy.schema.json` | Automated QA gates and routing | never |
| `recording-event-log.schema.json` | Event batches from the device | app → server |
| `recording-sidecar.schema.json` | One line of the frame, loss and motion file ([rules](RECORDING_SIDECAR.md)) | app → server |
| `task-bundle-manifest.schema.json` | Exact versions allowed for one reservation | signed |
| `model-bundle-manifest.schema.json` | On-device models of one detection release ([rules](MODEL_BUNDLE.md)) | signed |
| `annotation-proposal.schema.json` | Model output for one video range ([rules](ANNOTATION_PROPOSAL.md)) | never |
| `signed-artifact.schema.json` | Ed25519 envelope | yes |
| `common.schema.json` | Shared definitions | – |

- `examples/`: one valid, synthetic document per schema. The numbers are test data, not recommendations.
- `cases/`: valid and invalid variants. Each case is an RFC 6902 patch on the example (`add`, `replace`, `remove`).
  `expect` is `null` for valid, `{keyword, path}` for the schema rule that must fail, or `{semantic}` for a rule from
  `semantic_issues()`.
- `test-vectors/signing.json`: canonical JSON and signature vectors for Python, Kotlin, Swift and any other backend language.
- `test-vectors/model-bundle.json`, `object-coverage.json` and `hand-coverage.json`: model signature and choice, and the coverage machines (C6).
- `test-vectors/prompt-resolver.json`: which guidance prompt is shown or suppressed ([rules](PROMPTS.md), C7).
- `test-vectors/image-quality.json`: dark, bright and unstable samples and their warnings ([rules](IMAGE_QUALITY.md), C7).
- `signing-keys.json`: production public keys that the apps pin.

The API image only contains `backend/`. After changing a schema, run `python scripts/sync_capture_schemas.py` from `backend/`.

Run from `backend/`: `python -m pytest -q tests/test_capture_contracts.py tests/test_capture_openapi.py`

A published schema version never changes meaning. A breaking change gets a new `schema_version` and a new `$id`.
