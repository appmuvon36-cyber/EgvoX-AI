# Capture Phase C3: iOS app

- Date: 2026-12-28. Scope: the iOS part of C3. The server, console and Android report separately.
- Requirements: FR-C-10 to FR-C-17, client side; SEC-APP-1, 3, 6, 7. The test recording of FR-C-15 needs the camera and is in C4.
- Dependencies: the C3 contract and endpoints, shared strings and tokens.
- Touches: `apps/capture/ios`, `.github/workflows/capture-ios.yml`. No server table, migration or endpoint.
- Evidence required: contract, rule and signature tests, UI flow, accessibility audit, release build and bundle scan.

## 1. Delivered

| Requirement | Behaviour | Location in `apps/capture/ios` |
|---|---|---|
| FR-C-10 | Task list, filters that work after all pages are loaded, honest empty state, encrypted copy for reading offline | `CaptureCore`: `Tasks`, `TaskRepository`; `Features/TasksView` |
| FR-C-11 | Detail with goal, steps, objects, prohibited scenes, mounting, audio and criteria. The reward is shown as the server sent it | `Features/TaskFlowView` |
| FR-C-12 | Reserve with an idempotency key that a retry reuses, release after confirmation, server state after the timer ends | `CaptureCore`: `TaskRepository`; `Features/TaskFlowView` |
| FR-C-13 | Both documents are refused unless signature, key ID, hash, task and expiry match. There is no way to continue anyway | `CaptureCore`: `TaskBundle`, `SigningKeys`, `CaptureProfile` |
| FR-C-14 | Resolution, frame rate, codec and motion sensor against the signed profile | `CaptureCore`: `Readiness`; `Platform/DeviceProfile` |
| FR-C-15 | Camera permission, storage, battery, temperature, network, headstrap tutorial | `Features/PreparationView`, `Platform/PhoneState` |
| FR-C-16 | Procedure, prohibited scenes, consent and the server's minimum age. Both boxes start empty | `Features/ConsentView` |
| FR-C-17 | An expired or stopped reservation or bundle blocks the start | `Features/TaskFlowView`, `Features/RecorderView` |

Two gaps of C2 are closed: a registered phone opens offline, and a 403 for an unbound phone registers it once and repeats the command.

## 2. Decisions

- **Limits come only from the signed profile.** A missing storage, battery or temperature limit makes that row information.
- **Signing keys** are bundled from `packages/json-schemas/capture/signing-keys.json`, which is empty. **Every real bundle is refused
  today.** The published test key is refused by the CI scan.
- **Test support** (`Platform/TestSupport.swift`) passes a test key and a drawn camera to UI tests. It is compiled in debug builds
  only, and CI checks that the release bundle does not contain it.

## 3. Checks run

[Run 52215341245](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/52215341245) on `984af05`: CaptureCore, app and UI tests passed except the accessibility audit, which found three filter labels
that did not follow the text size. After the fix the audit, the release build and the bundle scan passed together with C4: see
`CAPTURE_PHASE_C4_IOS.md` section 3. Earlier runs failed on compile errors and
on UI findings that were fixed: hidden text at large sizes in the filter bar, and a reservation that could not be released from
the consent and phone check screens.

## 4. Security notes

- The app calls FastAPI only and holds public keys only.
- Task data is sealed in the local database and erased when the session ends. Bundles are verified again on use.
- Text from the server is shown as plain text.

## 5. Gaps

| Point | State |
|---|---|
| Any C3 command against the production API | UNVERIFIED. `api.egvox.com` answered 404 for `/api/v1/capture/tasks` on 2026-12-28. Tests use answers written from the contract |
| A bundle signed by the server | UNVERIFIED. No production key exists |
| Physical iPhone, VoiceOver | UNVERIFIED |
| Simulator screenshots | Kept as CI artifacts; not reviewed by anyone, because the build session cannot reach GitHub's artifact storage |
| Headstrap photos | Missing owner asset. The tutorial has text only |

## 6. Owner decisions

- **OD-C5:** the country documents are drafts until they are approved and published. Until then tasks cannot be taken.
- **OD-C6:** audio default.
- **OD-C2:** Apple team and app identifier.

## 7. Next

C4 iOS, in `CAPTURE_PHASE_C4_IOS.md`.
