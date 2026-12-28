# EgvoX Capture: Internal Evaluation Protocol (OD-C1)

- Status: **recording allowed by the owner on 2026-12-27.** No recording has been made yet. No threshold is set.
- Purpose: measure how well movement, hand and object detection works on real phones, and choose thresholds from evidence.
- This is the only exception to `AGENTS.md` §9. Everything that is not listed as allowed here stays forbidden.

## 1. What is allowed

| Allowed | Not allowed |
|---|---|
| Team members who agreed to be recorded | Contributors, customers, the public, minors |
| Recording on physical phones | A public pilot or field trial |
| Using recordings to measure and to choose thresholds | Training or fine-tuning a model with them |
| Local builds with a local backend | Production accounts, production data, payments or any real transaction |

Training on these recordings, or sending them to an outside provider, needs a new owner decision.

## 2. Before the first recording

1. The owner names the participants and the private place where recordings are kept. It is not this repository, and not the
   production buckets or tables.
2. Each participant agrees in writing: what is recorded, what it is used for, who can see it, and that they can withdraw. The
   owner supplies or approves the text. This document does not contain legal wording.
3. Recordings contain no other people, no faces, no documents, screens or addresses, and no customer premises. Audio is off
   until OD-C6 is decided. Location is off.
4. A withdrawn recording is deleted with its annotations and derived files. Reports that used it are marked and measured again.

## 3. What to record

Each recording has an ID, a participant code instead of a name, phone model, OS version, mounting, lens, resolution, frame rate and
the condition it covers. Each condition below is recorded by more than one person and on more than one phone model.

| Condition | Causes covered (engine design §11.2) |
|---|---|
| Normal work, both hands in view, good light | Baseline |
| Hands leaving the frame and touching the edge, on purpose | M-1 |
| One hand hidden by the object or the other hand | M-2 |
| Dim light, strong backlight, fast movement | M-3 |
| Normal head and hand-held movement, then deliberate shaking and fast turns; marked too dark, too bright or shaking by a person | Device warnings (engine design §3.6) |
| Very short actions, such as one press or one tap | M-4 |
| Phone under load or warm, long recording | M-5 |
| A pause, and an interruption by a call or by leaving the app | M-6 |
| Finger movement without hand travel | M-7 |
| Each hand doing something different | M-8 |
| Several quick actions in a row | M-9 |
| An action that is not in the label list | M-10 |
| Walking and turning the head while working | M-11 |
| A required step left out, and steps in the wrong order | M-13 |
| Hands resting, no task movement | False alarms |

M-12 (detector failure) and M-14 (careless review) are tested in code and in the workflow, not by recording.

The number of recordings is not fixed here. It follows from how precise the result must be. Every rate is reported with its
count and a confidence interval, so a set that is too small is visible.

## 4. Ground truth

1. Two people annotate each recording independently. They see no model output and not each other's work.
2. A third person resolves the differences. The original two versions are kept.
3. Agreement is reported before any model is measured. If people do not agree on a label, the label definition is fixed first.

## 5. Measuring

- Recordings are split by participant: one part to choose thresholds, one part to report results. The report part is not looked at
  while choosing. No participant is in both.
- Results are reported per condition and per phone model, not only as an average.
- Limits for light warnings are measured on the same small copy of the frame that the app checks
  ([size rule](../../packages/json-schemas/capture/IMAGE_QUALITY.md)), not on the full video frame.
- Measures: missed movements, false alarms, start and end error in milliseconds, wrong prompts, delay, dropped frames, temperature
  and battery use.
- Each report names the model version, the app commit, the data set version and the date. A new model version needs a new report.
- The owner sets the thresholds from the report. They then go into a published profile or QA Policy with the report ID. Until
  then, detection and voice guidance stay disabled.

The tool for this is `backend/scripts/capture_evaluate.py`. Its header describes the folder layout. `agreement` compares the two
independent annotations. `measure` compares a model with the ground truth, per hand, per condition and per phone. It refuses a
data set with a participant in both parts, names instead of codes, or missing files. It never picks a threshold, and it does not
measure wrong prompts, delay, dropped frames, temperature or battery. Those come from the app in C4, C6 and C7.

## 6. Order

| Step | When | Note |
|---|---|---|
| A. Compare candidate models on videos made with the phone's normal camera app | From now, after §2 | Shows which models are worth integrating. It cannot set device thresholds. |
| B. Check recording on the phones | C4 | Uses the Capture app, with the sidecar of engine design §11.3 |
| C. Measure detection on the phones | C6 | The first results that can set thresholds |
| D. Measure voice prompts | C7 | Also needs OD-C6 |
| E. Measure QA routing against ground truth | C10 | |

## 7. Limits

The team is small and knows the task. Results may be better than with real contributors, and they do not show how detection behaves
for people, homes, skin tones, lighting or phones that are not in the set. Each report lists what was not covered.
