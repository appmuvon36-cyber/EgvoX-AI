# Annotation proposal

`annotation-proposal.schema.json` is what one model version found in one range of one media version (C9, engine design §6.2).
It is evidence for the reviewer and a draft for the annotator. It has no status, cannot accept anything, and is never sent to
the contributor or the capture app. It stays on the server, so it is not signed.

## Before it is stored

The document is untrusted worker output. Any failure fails the job; nothing is repaired or dropped.

1. It passes the schema and `semantic_issues()`: `duplicate_item_id`, `range_order`, `outside_range`, `evidence_outside_item`,
   `box_outside_frame`, `reserved_label`.
2. `inference_job_id`, `media_version_id`, `media_sha256`, `model_version_id`, `annotation_schema_version_id`, `range` and
   `sampling.base_fps_milli` equal those of the job. The server compares them; it never takes them from the document.
3. With an annotation schema: `geometry` equals that of the schema version, and every label is in it.

## Meaning

- `confidence_permille` is the model's own score, rounded to the nearest integer. It is not a probability of being right, and
  scores of two model versions cannot be compared.
- `hands` are the contributor's left and right hand, not the sides of the image. An empty list means not known.
- `failed_ranges` say where there is no result. A failed range is never the same as "nothing found".
- More than 5,000 items: the job is split into ranges, one document each. Nothing is cut off silently.
- `no_task_movement`, `not_observable` and `other_movement` close an interval of the movement ledger. Only a person may use them.

## Draft for a Phase 12 task

A draft is only made when `annotation_schema_version_id` is the task's schema version and the task's media version matches.

| Proposal | Draft |
|---|---|
| `id`, `label` | unchanged. The `p…` ID shows that the item came from a model; an item that a person adds gets another ID |
| segment | `start_ms`, `end_ms`, cut to the task's range. Dropped when nothing is left |
| box | kept when `task start <= frame_ms < task end`, or `<=` for the last task. `x`, `y`, `w`, `h` = ppm / 1,000,000 |
| `track_id` | unchanged. `null` cannot become a draft when the schema has `allow_tracks` |
| classification | only when the proposal's range equals the task's range |

Confidence, hands and evidence frames stay in the proposal and are looked up by ID. Attributes start empty,
with one exception: when the schema has `coverage: "per_hand"`, a segment gets `hand` = `left`, `right`, or `both` for two hands.
It stays empty when `hands` is empty, or when there are two and the schema has no option `both`.
