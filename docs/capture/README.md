# EgvoX Capture — document set

EgvoX Capture is the native Android/iOS contributor app for task-aware egocentric video capture. It runs on the same
EgvoX platform as the Marketplace: one account, one Supabase database, one FastAPI API, one ledger.

| Document | Purpose |
|---|---|
| [EGVOX_CAPTURE_MASTER_PRD.md](EGVOX_CAPTURE_MASTER_PRD.md) | Product requirements (ID): personas, journeys, FR-C requirements, state machines, acceptance |
| [CAPTURE_ENGINEERING_SPEC.md](CAPTURE_ENGINEERING_SPEC.md) | Architecture, table reconciliation, API surface, upload, queues, AI scope, security, testing |
| [CAPTURE_IMPLEMENTATION_PHASES.md](CAPTURE_IMPLEMENTATION_PHASES.md) | Phases C0–C13 with gates and evidence |
| [CAPTURE_EXECUTION_PLAN.md](CAPTURE_EXECUTION_PLAN.md) | Ringkasan, konflik, dan rencana C0–C12 dengan file, tes, dan gate (ID) |
| [CAPTURE_RIGHTS_CHECKLIST.md](CAPTURE_RIGHTS_CHECKLIST.md) | Consent and rights checklist before a task is released |
| [legal/](legal/README.md) | Draf teks persetujuan dan larangan rekam untuk ID, MY, SG, PH (belum diterbitkan, menunggu tinjauan owner dan pengacara) |
| [../../packages/json-schemas/capture](../../packages/json-schemas/capture/README.md) | JSON Schemas, canonical JSON and signing contract |
| [../../packages/api-contracts/capture](../../packages/api-contracts/capture/openapi-c2-c5.draft.yaml) | OpenAPI draft for C2–C5 |
| [CAPTURE_UI_UX_SPEC.md](CAPTURE_UI_UX_SPEC.md) | Visual language, anti-AI-slop rules, gradient rules, screens A–L |
| [CAPTURE_SCREEN_STATES.md](CAPTURE_SCREEN_STATES.md) | Screen flow, states, copy keys, contract-to-text mapping, findings on the UI spec |
| [CAPTURE_ADMIN_CONSOLE.md](CAPTURE_ADMIN_CONSOLE.md) | Web console screens for Capture tasks, recording profiles and minimum age: fields, states, EN/ID copy |
| [CAPTURE_ENGINE_DESIGN.md](CAPTURE_ENGINE_DESIGN.md) | Design for review: on-device engine, workflow, annotation proposals, automated QA evidence (C6–C10) |
| [CAPTURE_EVALUATION_PROTOCOL.md](CAPTURE_EVALUATION_PROTOCOL.md) | Rules for team test recordings on physical phones (OD-C1, allowed 2026-12-27) |
| [AGENTS_CAPTURE.md](AGENTS_CAPTURE.md) | Implementation rules for Capture (adds to root AGENTS.md) |
| [../security/CAPTURE_THREAT_MODEL.md](../security/CAPTURE_THREAT_MODEL.md) | Threat model, findings in shared code, security requirements per layer and phase |
| [mockups/capture-key-screens.html](mockups/capture-key-screens.html) | Static layout mockup (example data, labelled) |
| [CLAUDE_PROJECT_SETUP.md](CLAUDE_PROJECT_SETUP.md) | Cara melanjutkan di Claude Project: knowledge, instructions, prompts |
| [SOURCE_EGVOX_CAPTURE_MASTER_SYSTEM_ARCHITECTURE.md](SOURCE_EGVOX_CAPTURE_MASTER_SYSTEM_ARCHITECTURE.md) | Owner-supplied architecture v1.0 (input; reconciled by the documents above) |
| [../engineering/ADR-0005-egvox-capture-native-app.md](../engineering/ADR-0005-egvox-capture-native-app.md) | PRD revision decision and open owner decisions |
| [../engineering/ADR-0006-capture-model-router-memory-llm.md](../engineering/ADR-0006-capture-model-router-memory-llm.md) | Accepted (staged): model router, structured memory, staff-only text LLM |

Where the source architecture conflicts with AGENTS.md, the reconciled documents win. The conflicts are: staging, AI
scope, the Rust service count, and pilot-derived thresholds. ADR-0005 explains each one.
