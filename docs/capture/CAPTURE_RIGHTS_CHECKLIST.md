# EgvoX Capture: consent and rights checklist per task

Phase C1 contract. Data Operations completes it before a task is released (`MASTER_PRD.md` §10.3, Capture PRD §4.2). It is the
meaning of the `RightsGate` object in `packages/api-contracts/capture/openapi-c2-c5.draft.yaml`.

- All eight items must be true. Otherwise release returns `409 rights_gate_incomplete`.
- An item is true only when its evidence exists. The API records who confirmed it and when, as an audit event (C3).
- Where a server record exists (consent text, prohibited scenes, audio policy, retention), the server checks the record itself. A
  staff tick alone is not enough.
- This document contains no legal text, age or country rule. Those come from reviewed country configuration (OD-C5).

| Item | True when | Evidence today | Gap |
|---|---|---|---|
| `purpose_recorded` | The purpose of recording is written in the task, in English and Indonesian | `content.purpose` of the task (C3) | None |
| `contributor_consent_ready` | A published consent text exists for every allowed country and language | None: `country_legal_documents` has no capture consent kind | New kind `capture_consent` (C3) and reviewed text (OD-C5) |
| `bystander_rules_ready` | The SOP says what to do with other people in view | `capture_sop_versions`; checked per file by `media_rights_declarations.bystander_handling` | None |
| `prohibited_scenes_ready` | A published prohibited-scene list and minimum age exist for every allowed country and language | None | New kind `capture_prohibited_scenes` (C3) and reviewed text (OD-C5) |
| `audio_policy_decided` | The published profile says `off` or `on` | Profile schema refuses an undecided value | OD-C6 for the default |
| `retention_ready` | An active retention policy covers the media | `retention_policies`, `retention_policy_versions` | Policy content is an owner decision |
| `training_permission_recorded` | The Work Order terms or official contract state whether AI training is allowed. "Not allowed" is a valid answer | Work Order term version | The export must respect the answer |
| `export_scope_recorded` | The allowed recipient and delivery scope are recorded | Work Order term version or official project scope | None |

"Every allowed country" means a document for that country itself. The `ZZ` fallback does not count. "Every language" means `en` and `id`.

Each contributor accepts the exact document versions of their own country before the first recording (FR-C-16).

After recording, `media_rights_declarations` still applies to each media version. This checklist does not replace it.
