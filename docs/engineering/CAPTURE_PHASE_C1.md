# Capture Phase C1: contract foundation

- Date: 2026-12-27. Contracts: commit `90d9fbb`, with review changes in the commit that adds this file. Threat model: `b32e89b`.
- Scope: `CAPTURE_IMPLEMENTATION_PHASES.md` C1. No endpoint, table or app feature is implemented in this phase.

## 1. Delivered

| Deliverable | Location |
|---|---|
| Schemas: Capture Profile (authoring and published), prompt catalog, QA Policy, recording event log, task bundle manifest, signed envelope | `packages/json-schemas/capture/*.schema.json` |
| Valid and invalid examples | `packages/json-schemas/capture/examples`, `cases` |
| Canonical JSON and Ed25519 specification, shared vectors | `packages/json-schemas/capture/CANONICAL_JSON_AND_SIGNING.md`, `test-vectors/signing.json` |
| Reference implementation and cross-field rules | `backend/domains/capture/contracts.py` |
| OpenAPI 3.1 draft, C2–C5 | `packages/api-contracts/capture/openapi-c2-c5.draft.yaml` |
| Consent and rights checklist | `docs/capture/CAPTURE_RIGHTS_CHECKLIST.md` |
| Threat model addendum | `docs/security/CAPTURE_THREAT_MODEL.md` |
| Summary, conflicts and C0–C12 plan (ID) | `docs/capture/CAPTURE_EXECUTION_PLAN.md` |

- Migrations: none. Deployed endpoints: none. Supabase and Railway: read-only.
- New development dependencies in `backend/pyproject.toml`: `jsonschema`, `openapi-spec-validator`, `PyYAML`. No runtime dependency.

## 2. Contract decisions

- Numbers are integers. A fractional number is refused, because float formatting differs between languages.
- An undecided owner value is `{"owner_decision": "OD-Cx", "status": "unset"}`. Detection and voice cannot be enabled while one of
  their values is unset, and a profile without an audio decision cannot be published. Zero is not accepted as a threshold.
- Verify the signature first, then the hash, then parse. The signature covers the artefact type and key ID.
- QA Policy has no score, weight or automatic acceptance. A failed hard gate can only give `PROCESSING_FAILED` or `POLICY_BLOCKED`.
- Event payloads are closed objects without free text or location fields. Device evidence is always `device_advisory`.
- Capture requests carry `X-Egvox-Device-Id`, except device registration and management.
- The security track reviewed the signing specification and the OpenAPI draft. It found no signing flaw. Its eight contract
  suggestions are included: session-bound devices, an idempotency error code, device scope, deferred App Attest assertions, a
  provisional upload maximum, cache control, server-checked rights items and refusal of the test key.
- Endpoints that the engineering spec did not list are marked `x-proposed`.

## 3. Checks run

| Check | Result |
|---|---|
| `python -m pytest -q tests/test_capture_contracts.py tests/test_capture_openapi.py` | 114 passed |
| `python -m pytest -q` (whole backend) | 395 passed (293 before this phase); 12 signature refusal vectors were added afterwards |
| `ruff check shared app domains workers tests --select F` | Passed |
| `python -m compileall app domains shared workers` | Passed |
| gitleaks 8.30.1 with the repository configuration, on `backend` and `packages` | No leaks |
| GitHub Actions, [run 52148457563](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/52148457563) on `85c79e0` | All 6 jobs passed. This commit contains the contracts, but not the 12 refusal vectors added in `1404f5a` |

The commands run from `backend/` after `python -m pip install -e ".[dev]"`.

Not run: pgTAP and migration validation (no migration), and the web and app builds locally (no code there changed).

## 4. Security notes

- The only private key in the tests is the public RFC 8032 test key. The code never loads a signing key; C3 passes one from the
  server secret store.
- Requests cannot carry a price, currency, coordinates or acceptance state; a test checks this.
- Findings in shared code are in the threat model. F0 (production database login) needs the owner now.

## 5. UNVERIFIED

- Kotlin and Swift verification of the shared vectors: starts with C2.
- Ed25519 support per Android API level: library choice in C2.

## 6. Owner decisions

The owner approved C1 and the start of C2 on 2026-12-27 after receiving the C1 report. This does not authorize a production
migration or deploy.

OD-C1 to OD-C6 are open. None was assumed. ADR-0006 was accepted as the staged option and adds phase C13; it changes no C1 contract.

## 7. Next implementation phase

C2, native foundation: `capture_devices` and attestation migration with pgTAP, device and telemetry endpoints, and the two app shells
with sign-in. Applying the migration to production and deploying need separate owner authorization.
