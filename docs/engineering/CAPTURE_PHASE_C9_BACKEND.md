# EgvoX Capture C9: annotation, the part without inference

Scope: FR-C-62 (people annotate and an independent person decides) for Capture recordings, and the submission check of CAPTURE_ENGINE_DESIGN §11.6. FR-C-61
(model proposals) waits for OD-C4.

- Dependencies: Phase 12 annotation workspace, C10 (a recording must be accepted by QA first).
- Touched tables: none. No migration. No new endpoint and no change in the Capture OpenAPI contract.
- Not in production yet: it needs one egvox-api deploy and one deploy of the web app. It can go along with the next one.

## 1. Delivered

- An annotation schema of a segment service can ask for full time coverage with the optional key `coverage`:
  - `range`: every moment of the task lies in a segment;
  - `per_hand`: the same for the left and the right hand separately. It needs a required attribute `hand` (left, right, optionally both).
- Such a schema must have the labels `no_task_movement`, `not_observable` and `other_movement`, so nobody has to invent an action to close a gap.
- The server refuses a submission that leaves an interval open and names the interval. Saving a draft shows the same messages as a hint.
- The web workspace shows how many intervals are open, marks them on the timeline, and opens the next one with its times and hand filled in. The schema builder
  offers the choice and adds the labels and the attribute.
- A definition without the key is stored and hashed exactly as before.

## 2. Files

`backend/domains/annotation/rules.py`, `apps/web/workspace/AnnotationViews.tsx`, `backend/tests/test_phase12_annotation.py`, `backend/tests/test_capture_annotation.py`.

## 3. Security

- No new permission, route or grant. A submission still needs the signed-in annotator of the task; the reviewer must be someone else (Phase 12).
- Only the server decides. The count in the browser is a help for the annotator.

## 4. Checks run

| Check | Result |
|---|---|
| `test_phase12_annotation.py` | 23 passed, with the new coverage rules |
| `test_capture_annotation.py` | 1 passed, through the real API: refused before QA acceptance, refused with an open interval, stored as the annotator's after closing it |
| Browser and server rule on 3,000 random tasks | Same open intervals |
| TypeScript, ESLint, ruff | Passed |
| Workspace in Chromium with a synthetic task | Open interval found, filled for the right hand, and saved |

## 5. Gaps

- `annotation_proposals` and `inference_jobs` do not exist yet. Nothing would fill them before a model and a host are chosen, and their contract is not written.
- The movement ledger (§11.5) needs hand and contact detection. Until then the annotator watches the whole clip; the system cannot point at a missed movement.
- `other_movement` is not reported per project yet.
- UNVERIFIED: the workspace in production with a signed-in annotator.

## 6. Owner decisions

- OD-C4: where models run on the server. A CPU benchmark is the proposed first step; it needs the internal recordings of OD-C1.

## 7. Tahapan Implementasi Selanjutnya

1. Team recordings (OD-C1), then a model and CPU benchmark, then OD-C4.
2. Proposal contract, `inference_jobs`, `annotation_proposals`, and proposals as a starting draft.
3. C11 after OD-C3.
