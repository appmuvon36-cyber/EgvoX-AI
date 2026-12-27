# ADR-0006: Model router, memory and LLM for EgvoX Capture

- Status: **Accepted** by the owner on 2026-12-27, as the staged option: A, B and C accepted, D rejected; VLM and pgvector
  excluded. Acceptance does not start any work. Each phase still needs its own authorization.
- Requested by the owner on 2026-12-27 as part of the Capture work split.
- Scope: Capture only. The Marketplace keeps the AGENTS §1 rule of no AI features.
- Depends on: ADR-0005, `docs/capture/CAPTURE_ENGINE_DESIGN.md`.

ADR-0005 says that each of these capabilities needs its own decision and an evaluation plan. This ADR therefore contains
separate decisions. The owner can accept some and reject others.

## Context

- ADR-0005 allows on-device detection, annotation proposals and automated QA evidence. It excludes LLM/VLM, agents and vector
  memory. AGENTS §1 also excludes model routing, and §15 does not lift that for Capture.
- The source architecture (§14, §18, §19) describes a router, six kinds of memory and eight agents.
- No Capture model exists yet, and no evaluation data exists (OD-C1). So nothing here can be justified by measurements today.
- The core flow of record, upload, QA and payment works without any part of this ADR.

## Decision A: Model router

**Proposal: accept a deterministic router, built only when a purpose has two approved models.**

Until then, C9 uses a fixed binding: one purpose, one active model version from `model_versions`. That needs no router.

When it is built:

- It is a pure function in the backend. It is not a service, and no model takes part in the choice.
- Input: purpose, data-rights scope, required region, project budget left, and the approved models. Output: one model version
  and an ordered fallback list, or a refusal.
- Filters apply first and cannot be overridden: registry status, rights, region, budget. Cost and latency only order what is
  left.
- The routing table is a versioned, immutable artefact like the Capture Profile.
- Each `inference_jobs` row stores the routing version, the chosen model and the reason. A fallback is always recorded.
- A fallback model needs its own evaluation. If no approved model is available, the job waits or ends as `not_evaluated`.

Provider adapters share one typed interface with timeouts, cancellation, error mapping and output validation. Provider names
do not appear in business code.

## Decision B: Memory

**Proposal: accept structured memory on existing tables. Do not add a vector store.**

"Memory" means controlled context, not stored conversations or profiles of people. Most of it already exists:

| Memory type (source §18.1) | Where it lives | New storage |
|---|---|---|
| Task | Specification, SOP, profile, QA policy and schema versions | None |
| Recording context | `capture_recordings`, `capture_recording_events`, evaluations | None beyond ADR-0005 |
| Contributor preferences | `user_preferences` (language and similar settings) | Possibly a prompt-volume setting in C7 |
| Workflow | `media_processing_jobs` | None |
| Model evaluation | `model_versions` and evaluation reports | None beyond ADR-0005 |
| Annotation context | `annotation_schema_versions`, accepted submissions, reason codes | None |

Rules:

- Context for a model is assembled by a server function with an explicit list of allowed fields per purpose, after the
  organization, project and rights checks.
- No context crosses organizations. No inferred traits about contributors are stored.
- Text that a model wrote is never stored as fact. Only a human-confirmed value is.
- Retention, legal hold and DSR rules apply to whatever the context came from.

**pgvector is deferred.** The likely content is label definitions and reviewer guidance: small, structured, and already
filtered by project and schema version. Reconsider when a measured retrieval task fails with ordinary filters and
PostgreSQL full-text search. It would then need its own ADR.

## Decision C: LLM

**Proposal: accept two text-only uses for staff, after C10 works without them.**

| Use | Input | Output | Who approves |
|---|---|---|---|
| C-1. Explain a QA evaluation to a reviewer | Rule results and reason codes from `capture_qa_evaluations` | Short explanation in EN or ID, next to the original results | The reviewer decides from the evidence; the text has no effect |
| C-2. Draft a structured task specification from a brief | A brief entered by Operations staff | Draft fields in the existing specification catalog | Staff review each field, then publish through the normal path |

Both live in the Capture Operations console. Neither is shown to contributors.

Limits:

- No video, frames, audio, names, contact data, prices, balances or earnings are sent to the model.
- The brief and all retrieved text are data, not instructions. The model has no tools, no database access and no ability to
  trigger actions.
- Output must match a JSON Schema. C-1 may cite only rule IDs that are in its input. Anything else is discarded, and the page
  shows the deterministic results alone.
- Output is labelled as AI-generated. The text is stored with model, prompt version and input hash.
- The feature can be switched off without affecting QA, payment or publishing.
- Voice prompts still come only from the approved catalog.

**VLM is not included.** Describing video means sending footage of people and workplaces to a model, probably at a third
party. It needs OD-C4, OD-C5, contract terms, and its own ADR.

## Decision D: Agents

**Proposal: reject for now.** The proposed agents are either deterministic functions (guidance, dataset validation, review
triage) or covered by C-1 and C-2. An agent that selects its own tools adds risk without a use that needs it.

## Provider requirements for Decision C

No provider is chosen here. The owner chooses one, based on:

1. contract terms that exclude training on our data;
2. retention period and deletion;
3. processing region and the transfer rules of the countries where Capture operates, confirmed by legal review;
4. structured output support and quality in Indonesian and English;
5. price per evaluation at the expected volume;
6. a version that can be pinned.

Keys live in the Railway secret store. They never reach a client.

## Evaluation plan

Thresholds are owner decisions, set before the evaluation runs, so that results cannot shape them.

| Item | Evidence before activation |
|---|---|
| A | Tests for each filter, including no eligible model, exhausted budget and revoked model. Same input gives the same route. |
| B | Tests that context for one organization never contains data of another, and that disallowed fields are absent. |
| C-1 | Human rating on synthetic evaluations: is every statement supported by a rule result? Share of unsupported statements, in EN and ID. |
| C-2 | Synthetic briefs with expert reference drafts: fields correct, missing and invented. |
| C, security | Injection attempts inside briefs and evidence text; attempts to extract other data. |

Synthetic inputs are used only in tests (AGENTS §4). No contributor or customer data is used for evaluation without
recorded rights.

## Effect on phases and documents

- No change to C1 through C10. Decision A starts inside C9 or later. Decision C is a new phase, **C13**, after C10. The number
  avoids renumbering C11 and C12.
- AGENTS §15, AGENTS_CAPTURE §7, the Capture PRD (§1.3), the Engineering Spec (§8) and the phase plan were updated in the commit
  that marked this ADR as accepted.

## Options considered

| Option | Benefit | Cost |
|---|---|---|
| **Staged: A, B and C as proposed (recommended)** | The three requested parts get a defined, testable place. The core flow does not depend on them. | LLM features arrive after C10. |
| Full source architecture: VLM, agents and pgvector too | Widest feature set | Footage goes to more processors. Eight agents to secure and evaluate. No evidence yet that they are needed. |
| Keep ADR-0005 only | Least work and risk | No LLM help for reviewers or for specification drafting. |

## Open owner decisions

1. The LLM provider and its contract, before C13 starts.
2. The evaluation thresholds, before the C13 evaluation runs.
