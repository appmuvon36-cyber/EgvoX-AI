# EGVOX CAPTURE

## Master System Architecture & Engineering Specification

**Version:** 1.0\
**Date:** 28 December 2026\
**Status:** Target architecture / engineering blueprint\
**Platforms:** Android and iOS native applications only\
**Product:** EgvoX Capture\
**Parent ecosystem:** EgvoX Marketplace and EgvoX Operations

------------------------------------------------------------------------

# 1. Executive Summary

EgvoX Capture is a dedicated native mobile production application for
collecting egocentric video and other task-defined multimodal data. It
is designed for video contributors, data collectors, annotators, and
production freelancers working on projects commissioned through the
EgvoX ecosystem.

The application is not a Marketplace client with a camera screen added.
It is a purpose-built production tool that guides contributors before
and during recording, captures media and synchronized metadata, performs
on-device quality checks, uploads evidence reliably, and initiates
server-side annotation and quality assurance.

Its defining capability is **task-aware capture**:

1.  An enterprise project defines what must be recorded, which objects
    and actions matter, the permitted capture conditions, and the
    acceptance criteria.
2.  EgvoX Capture converts that specification into a versioned Capture
    Profile and Annotation Schema.
3.  During recording, on-device computer vision checks whether required
    hands, objects, interactions, framing, and recording conditions are
    visible.
4.  When the view is unsuitable, the application gives a visual and
    spoken instruction, such as "Move the camera slightly down" or "The
    target object is not visible."
5.  After recording, media processing, AI annotation, technical QA,
    semantic QA, and policy checks run asynchronously.
6.  Uncertain or high-risk results are routed to human review.
7.  Only accepted production units can create payable earning ledger
    entries.

The system must not claim that an object or action is present merely
because a model predicts it. Every automated result must retain
timestamps, model and policy versions, confidence, evidence references,
and review status.

## 1.1 Product boundaries

EgvoX Capture is a separate Android and iOS application. It is not a web
application or PWA.

It shares the EgvoX ecosystem's: - User identity and authentication. -
Enterprise projects, contracts, and task definitions. - Contributor
eligibility and assignment. - Backend business rules. - Supabase
PostgreSQL database and private storage. - Financial ledger, wallet, and
payout services. - Notifications, audit, and operations systems.

It has its own: - Native Android and iOS codebases. - Camera and sensor
integration. - On-device inference runtime. - Recording lifecycle and
offline queue. - Capture-specific UI/UX. - Local encrypted media
staging. - Capture telemetry and diagnostics.

## 1.2 Non-negotiable principles

-   One EgvoX identity; no separate Capture account.
-   One shared business data platform and database; no second product
    database.
-   FastAPI remains the shared public platform API and business control
    plane.
-   Rust services provide performance-sensitive media, event, and
    processing capabilities behind the platform boundary.
-   Mobile applications never receive database service-role credentials.
-   Mobile clients cannot directly approve QA or create final earnings.
-   Recording must remain usable when connectivity is poor or
    unavailable, subject to task authorization and local storage.
-   On-device detection is advisory and task-specific; final acceptance
    is server-controlled.
-   Every annotation, model output, QA decision, and earning has
    traceable provenance.
-   Audio prompts must be configurable, rate-limited, accessible, and
    suppressible where safety or task rules require.
-   Consent, privacy, data minimization, retention, and customer dataset
    rights are part of the product design, not post-launch additions.

------------------------------------------------------------------------

# 2. System Context and Product Ecosystem

## 2.1 Product topology

``` text
                         EGVOX ECOSYSTEM
                                |
             +------------------+------------------+
             |                  |                  |
      EGVOX MARKETPLACE   EGVOX CAPTURE     EGVOX OPERATIONS
      Business demand     Data production   Internal control
      Projects/contracts  Native Android    Review/monitoring
      Vendor services     Native iOS        Model/QA management
      Contributor access  Recording         Dataset delivery
             |                  |                  |
             +------------------+------------------+
                                |
                    SHARED PLATFORM CONTROL PLANE
                                |
             +------------------+------------------+
             |                  |                  |
         FastAPI            Supabase           Event/Worker
       Public API         PostgreSQL/Auth     Orchestration
       Business rules     Storage/Realtime    Durable jobs
             |                  |                  |
             +------------------+------------------+
                                |
                      RUST PROCESSING SERVICES
                                |
       Media ingest | Frame pipeline | Event processing
       Validation   | Video transforms | High-throughput workers
                                |
                        AI INTELLIGENCE LAYER
                                |
       Model Router | On-device models | GPU inference
       Annotation   | LLM/VLM          | QA engine
       Memory       | Policy engine    | Human review
```

## 2.2 Responsibility boundaries

  -----------------------------------------------------------------------
  Component               Owns                    Must not own
  ----------------------- ----------------------- -----------------------
  EgvoX Marketplace       Demand, projects,       Camera lifecycle
                          contracts, commercial   
                          workflows               

  EgvoX Capture           Recording UX, local     Final financial
                          capture, live guidance, approval
                          upload queue            

  EgvoX Operations        Internal review, policy Unrestricted direct
                          configuration,          database mutation
                          operational controls    

  FastAPI                 Public API, identity    Long-running video
                          integration, business   decoding in request
                          rules, authorization    handlers

  Rust services           High-throughput media   Independent user
                          and processing          identity or financial
                          workloads               truth

  Supabase                Shared relational       AI inference execution
                          state, auth, private    
                          object storage,         
                          realtime                

  AI platform             Detection, annotation,  Unreviewed financial
                          semantic reasoning, QA  writes
                          evidence                

  Financial domain        Ledger, balances,       Client-provided earning
                          payout lifecycle        amounts
  -----------------------------------------------------------------------

## 2.3 Shared identity

A user signs in once with the existing EgvoX account. The same identity
is used by Marketplace, Capture, and Operations according to the user's
roles and permissions.

Recommended roles include: - `contributor` - `annotator` - `reviewer` -
`project_manager` - `enterprise_manager` - `operations_admin` -
`security_admin` - `finance_operator`

Roles must be supplemented by resource-level authorization. A
contributor may access only tasks assigned or legitimately available to
that contributor. An enterprise user may access only the projects and
datasets covered by their organization membership and contract.

------------------------------------------------------------------------

# 3. Core User Journeys

## 3.1 Contributor journey

1.  Install EgvoX Capture from the authorized app store.
2.  Sign in using the existing EgvoX identity.
3.  Register and verify the device.
4.  Review profile, eligibility, safety, and recording permissions.
5.  Browse assigned or available tasks.
6.  Open a task and review instructions, required objects, target
    actions, camera position, duration, and payment terms.
7.  Download the task's versioned Capture Profile and Annotation Schema.
8.  Complete a camera positioning and environment readiness check.
9.  Start recording.
10. Receive live visual and spoken guidance when required objects or
    actions are not visible or capture quality falls below task
    thresholds.
11. Stop and preview the recording.
12. Run local preflight QA.
13. Save the session locally and upload when connectivity permits.
14. Follow server-side processing and annotation status.
15. View accepted, review-required, revision-required, or rejected
    results with evidence.
16. See payable earnings only after the server records an accepted
    production unit.
17. Request payout through the shared EgvoX financial system.

## 3.2 Enterprise journey

1.  Create a project in Marketplace or the authorized enterprise
    interface.
2.  Define dataset requirements and rights.
3.  Create tasks and acceptance criteria.
4.  Select or configure capture profiles and annotation schemas.
5.  Set the project QA policy and human-review thresholds.
6.  Assign tasks and contributor eligibility.
7.  Monitor production and processing.
8.  Review exceptions and disputed results.
9.  Approve dataset delivery.
10. Reconcile accepted units, project budget, and contributor earning
    liabilities.

## 3.3 Operations journey

Operations users monitor capture sessions, upload failures, AI jobs,
annotation quality, QA exceptions, model performance, processing costs,
fraud signals, and dataset delivery. Sensitive actions require explicit
permissions and audit records.

------------------------------------------------------------------------

# 4. Native Mobile Architecture

## 4.1 Technology choices

### Android

Recommended stack: - Kotlin. - Jetpack Compose for UI. - CameraX for
supported camera capture workflows. - Camera2 interop only where
advanced hardware controls are required and supported. - MediaCodec for
hardware-accelerated encode/decode paths where appropriate. - AndroidX
WorkManager for deferrable background upload and synchronization. - Room
for local structured state. - DataStore for non-sensitive preferences. -
Android Keystore for key protection. - LiteRT / TensorFlow Lite or
another validated on-device runtime for supported models. - MediaPipe
Tasks where its supported task/model capabilities match the
requirement. - ML Kit only where its capability, licensing, and data
handling meet the project requirements. - OkHttp/Ktor client for network
communication, with one standardized client policy.

### iOS

Recommended stack: - Swift. - SwiftUI for UI. - AVFoundation for camera
capture and audio session management. - Core Video and VideoToolbox for
frame and media processing. - Core ML for supported on-device models. -
Vision framework for supported image analysis tasks. - BackgroundTasks
and URLSession background transfers for permitted background work. -
SwiftData or Core Data for local structured state, selected
consistently. - Keychain for credentials and key material. - App Attest
and DeviceCheck as additional integrity signals where available.

### Shared architecture

Android and iOS should share: - OpenAPI contracts. - JSON Schema
definitions. - Annotation taxonomy and schema versions. - Capture
Profile definitions. - QA reason-code catalog. - Event names and payload
contracts. - Product design tokens and UX behavior specifications. -
Test fixtures and golden datasets.

Do not force a single cross-platform camera abstraction if it prevents
reliable access to native camera, codec, sensor, lifecycle, or
background-transfer capabilities. Native camera and recording modules
should remain platform-specific.

## 4.2 Mobile application layers

``` text
Presentation Layer
  Screens, navigation, state, accessibility, localization
       |
Application Layer
  Use cases, commands, session coordinator, state machines
       |
Domain Layer
  Task, Capture Profile, Recording, Media, Annotation, QA
       |
Platform Services
  Camera, microphone, sensors, storage, notifications, biometrics
       |
Data Layer
  API clients, local database, encrypted file manager, sync queue
       |
On-device Intelligence
  Frame sampler, detectors, tracker, quality evaluator, prompt engine
```

## 4.3 Suggested native module structure

``` text
capture/
  android/
    app/
    core/
      design-system/
      navigation/
      network/
      database/
      security/
      telemetry/
    feature/
      authentication/
      dashboard/
      tasks/
      task-detail/
      capture-setup/
      recording/
      recording-review/
      upload-center/
      production-status/
      annotation-review/
      earnings/
      profile/
    platform/
      camera/
      audio/
      sensors/
      media/
      inference/
      background-work/
      notifications/
    test/
      fixtures/
      device-tests/
      performance-tests/

  ios/
    App/
    Core/
      DesignSystem/
      Navigation/
      Networking/
      Persistence/
      Security/
      Telemetry/
    Features/
      Authentication/
      Dashboard/
      Tasks/
      TaskDetail/
      CaptureSetup/
      Recording/
      RecordingReview/
      UploadCenter/
      ProductionStatus/
      AnnotationReview/
      Earnings/
      Profile/
    Platform/
      Camera/
      Audio/
      Sensors/
      Media/
      Inference/
      BackgroundTransfer/
      Notifications/
    Tests/
```

------------------------------------------------------------------------

# 5. UI/UX Architecture

## 5.1 Design direction

EgvoX Capture should feel like a professional field-production
instrument rather than a social camera or a generic AI chatbot.

UX priorities: 1. Camera preview and task guidance must be immediately
understandable. 2. Critical capture warnings must be visible without
obscuring the target object. 3. Audio prompts must be short and
actionable. 4. Recording state must always be unmistakable. 5.
Contributors must know whether data is saved locally, uploaded,
processing, or accepted. 6. The interface must remain usable outdoors,
in changing light, and with one hand. 7. The interface must not imply
that a local AI prediction is a final QA decision.

Recommended visual language: - EgvoX brand teal and orange as restrained
accent colors. - High-contrast recording controls. - Dark camera preview
surface with accessible overlay contrast. - Clear typography and large
touch targets. - Minimal decoration and no unnecessary gradients. -
Distinct visual states for guidance, warning, recording, upload, and
acceptance.

## 5.2 Main navigation

Recommended bottom navigation: - Home - Tasks - Capture (central primary
action) - Production - Earnings

Profile, device management, support, and settings can be reached from
the Home header or profile area.

## 5.3 Screen inventory

### A. Authentication and onboarding

-   Splash and brand screen.
-   Sign in.
-   Account recovery.
-   Device registration.
-   Permission education.
-   Camera and microphone permission.
-   Notification permission.
-   Privacy and recording consent.
-   Contributor onboarding.
-   Headstrap setup tutorial.
-   Device compatibility test.

### B. Home

-   Assigned task summary.
-   Available tasks.
-   Active production session.
-   Upload queue status.
-   QA result summary.
-   Pending review count.
-   Accepted production units.
-   Available and pending earnings.
-   System notices.

### C. Task discovery

-   Available task list.
-   Search and filters.
-   Project/task category.
-   Required skill and eligibility.
-   Estimated duration.
-   Capture equipment requirement.
-   Rate and payment basis.
-   Task reservation state.

### D. Task detail

-   Task objective.
-   Reference images or permitted reference video.
-   Required object list.
-   Required action sequence.
-   Forbidden or unsafe actions.
-   Camera mounting instructions.
-   Minimum/maximum duration.
-   Resolution and frame-rate profile.
-   Audio requirements.
-   Privacy and consent instructions.
-   Acceptance criteria.
-   Payment calculation basis.
-   Task reservation and expiry.

### E. Capture preparation

-   Camera preview.
-   Camera selection and capability.
-   Headstrap positioning guide.
-   Horizon/framing guide.
-   Required object checklist.
-   Lighting and focus check.
-   Storage and battery check.
-   Network status.
-   Microphone state where allowed.
-   Sensor availability.
-   Test recording.
-   Start recording confirmation.

### F. Smart recording

-   Live camera preview.
-   Recording timer.
-   Recording indicator.
-   Task progress.
-   Required-object indicators.
-   Hand/interaction status.
-   Framing guide.
-   On-device detection state.
-   Quality warnings.
-   Spoken guidance state.
-   Pause/stop controls, subject to task policy.
-   Emergency stop and safety instructions.
-   Low-storage and thermal warnings.

### G. Recording review

-   Video playback.
-   Timeline and key moments.
-   Local quality findings.
-   Required object/action coverage.
-   Missing evidence warnings.
-   Retake or submit decision.
-   Local file integrity state.

### H. Upload center

-   Waiting to upload.
-   Uploading.
-   Paused.
-   Retry required.
-   Checksum verification.
-   Uploaded.
-   Server validation.
-   Upload history.

### I. Production status

-   Media validation.
-   AI processing.
-   Annotation generation.
-   QA processing.
-   Human review.
-   Revision requested.
-   Accepted.
-   Rejected.
-   Dataset delivery state where visible to contributor.

### J. Annotation review (role-dependent)

-   Video timeline.
-   Frame stepping.
-   Segment boundaries.
-   Action labels.
-   Object tracks.
-   Hand/object interaction.
-   Confidence and evidence.
-   Split/merge.
-   Edit and correction history.
-   Submit for review.

### K. Earnings

-   Pending estimate, clearly labeled as non-final.
-   Accepted units.
-   Approved earnings.
-   Adjustments with reasons.
-   Wallet balance.
-   Payout request.
-   Payout history.

### L. Settings and support

-   Camera configuration.
-   Audio prompt preferences.
-   Accessibility.
-   Language.
-   Offline storage management.
-   Privacy controls.
-   Device sessions.
-   Diagnostics export.
-   Help and support.

## 5.4 Recording screen layout

``` text
+--------------------------------------+
| Task: Assemble Component       [?]   |
| Recording 00:02:14     Storage: OK   |
+--------------------------------------+
|                                      |
|           LIVE CAMERA VIEW           |
|                                      |
|       [Target Object Bounding Box]   |
|       [Hand Left] [Hand Right]       |
|                                      |
|  Guidance: Target object is visible  |
|  Hand interaction: Detected          |
|                                      |
+--------------------------------------+
| Object A       OBJECT VISIBLE         |
| Action 2       WAITING FOR ACTION     |
| Framing        GOOD                   |
+--------------------------------------+
| [Pause]       [Stop & Review]         |
+--------------------------------------+
```

The real interface must adapt to screen size, camera orientation,
accessibility settings, and task profile. Detection overlays should be
visually distinct from the actual camera image and must not cover
critical evidence.

## 5.5 Accessibility and localization

-   English and Indonesian at minimum.
-   VoiceOver and TalkBack support.
-   High-contrast warning states.
-   Captions or visual equivalents for all audio guidance.
-   Haptic feedback as optional reinforcement.
-   Adjustable text size.
-   No warning conveyed only by color.
-   Voice prompts must not be the sole safety mechanism.

------------------------------------------------------------------------

# 6. Task Specification and Capture Profile Engine

## 6.1 Task Specification

Each task must define machine-readable requirements rather than relying
only on free-form text.

Recommended fields:

``` json
{
  "task_id": "uuid",
  "project_id": "uuid",
  "task_version": 3,
  "title": "Assemble a small component",
  "objective": "Record the required assembly sequence",
  "capture_profile_id": "uuid",
  "annotation_schema_id": "uuid",
  "qa_policy_id": "uuid",
  "required_objects": [
    {
      "object_key": "component",
      "display_name": "Target component",
      "required": true,
      "visibility_policy": "visible_during_interaction"
    }
  ],
  "required_actions": [
    {
      "action_key": "pick_up",
      "display_name": "Pick up component",
      "order": 1,
      "required": true
    },
    {
      "action_key": "assemble",
      "display_name": "Assemble component",
      "order": 2,
      "required": true
    }
  ],
  "duration": {
    "minimum_seconds": 20,
    "maximum_seconds": 180
  },
  "recording": {
    "resolution_profile": "task_defined",
    "fps": 30,
    "audio_policy": "disabled"
  }
}
```

This is an illustrative contract. Production schemas must use validated
JSON Schema/OpenAPI definitions and project-specific enumerations.

## 6.2 Capture Profile

Capture Profile determines: - Camera resolution and frame rate. -
Preferred orientation. - Camera position and mounting type. -
Field-of-view expectations. - Audio policy. - Sensor requirements. -
Duration bounds. - Minimum storage. - Thermal constraints. - On-device
model bundle. - Detection sampling rate. - Guidance thresholds. -
Required-object and action rules. - Offline permission and expiry.

Capture Profile is versioned and signed by the backend. A contributor
cannot edit acceptance-critical values locally.

## 6.3 Profile compatibility

Before recording, the app checks: - Device model and OS support. -
Camera capability. - Required frame rate and resolution. - Available
storage. - Battery level and power mode. - Thermal state. - Required
model availability. - Sensor availability. - Task validity and
reservation. - Profile signature and expiry.

If a device cannot satisfy a critical profile requirement, the app must
explain the limitation and prevent an invalid recording or request an
authorized alternative profile.

------------------------------------------------------------------------

# 7. Real-Time Capture Intelligence

## 7.1 Design objective

The real-time engine should detect whether the camera view contains the
objects and visual evidence required by the active task.

Example: a task requires a contributor to pick up a red cup and place it
on a table. During recording: - The app detects the cup. - It estimates
whether the cup is within the usable frame. - It detects hands. - It
estimates hand-object proximity or interaction. - It tracks the object
and hand over time. - It evaluates whether the required action is likely
occurring. - It warns the contributor if the target object leaves the
frame or evidence is insufficient.

This is a guidance system, not an infallible action judge.

## 7.2 On-device processing pipeline

``` text
Native Camera
    |
Frame Acquisition
    |
Frame Sampling / Resize / Color Conversion
    |
Task Model Bundle
    |
+------------------------------+
| Object Detector              |
| Hand / Landmark Detector     |
| Object Tracker               |
| Hand-Object Interaction      |
| Blur / Exposure / Occlusion  |
| Framing / Motion Estimator   |
+------------------------------+
    |
Temporal Evidence Aggregator
    |
Task Rule Evaluator
    |
Prompt Priority & Cooldown
    |
Visual Overlay + Audio + Haptic
    |
Local Event Log
```

## 7.3 Model responsibilities

  -----------------------------------------------------------------------
  Model or component      Responsibility          Typical output
  ----------------------- ----------------------- -----------------------
  Object detector         Detect target objects   Class, box, confidence

  Hand detector           Detect hands            Hand boxes/keypoints

  Hand landmark model     Estimate hand joints    Landmark coordinates

  Object tracker          Maintain object         Track ID
                          identity across frames  

  Hand tracker            Maintain hand identity  Track ID

  Interaction estimator   Estimate                Interaction score
                          proximity/contact       

  Action recognition      Estimate task-relevant  Action class and
                          action                  temporal score

  Segmentation model      Pixel-level object mask Mask
                          when needed             

  Blur evaluator          Estimate image          Quality score
                          sharpness               

  Exposure evaluator      Detect                  Quality score
                          under/overexposure      

  Occlusion evaluator     Estimate target         Occlusion score
                          visibility              

  Motion estimator        Estimate camera         Motion metrics
                          movement                

  Scene classifier        Identify                Scene labels
                          allowed/restricted      
                          scene classes where     
                          justified               
  -----------------------------------------------------------------------

Candidate technologies include MediaPipe, LiteRT, Core ML, Vision,
YOLO-family detectors, RT-DETR, ByteTrack, optical flow, and
task-specific temporal models. Model selection must be based on device
benchmarks, licensing, accuracy, latency, and dataset suitability. These
are candidates, not a commitment that every model is required.

## 7.4 Frame sampling strategy

Do not run every model on every camera frame by default.

Use a tiered pipeline: - Camera preview runs at the native display
rate. - Lightweight quality checks run at a configurable sampling
rate. - Object and hand detection run at a task-specific sampling
rate. - Tracking updates between detection frames. - Heavy action
recognition runs on temporal windows. - High-resolution analysis is
reserved for selected frames or post-recording processing.

Sampling frequency must adapt to task risk and device thermal state. The
app must record when detection is degraded or unavailable rather than
silently presenting stale results as live.

## 7.5 Detection state model

For each required object:

``` text
NOT_INITIALIZED
    |
SEARCHING
    |
+---+-------------------------+
|                             |
DETECTED                  NOT_DETECTED
|                             |
TRACKING                    LOST
|                             |
VISIBLE / PARTIAL          GRACE PERIOD
|                             |
INTERACTION_ESTIMATED      PROMPT REQUIRED
|                             |
EVIDENCE_CAPTURED          RECOVERY
```

A short detection loss should not immediately trigger a voice prompt.
Use a configurable grace period, temporal smoothing, and hysteresis to
prevent flickering warnings.

## 7.6 Required object coverage

For every required object, maintain: - Object key and class. - First
seen timestamp. - Last seen timestamp. - Visible duration. - Frame
coverage ratio. - Average and minimum confidence. - Occlusion
estimates. - Track continuity. - Interaction intervals. - Evidence frame
references. - Detection model version.

The system should distinguish: - Object never seen. - Object seen but
too briefly. - Object visible but too small. - Object partially
occluded. - Object visible but not interacted with. - Object interaction
likely observed. - Object evidence uncertain.

## 7.7 Hand and object interaction

A hand-object interaction is not established by bounding-box overlap
alone.

Possible evidence: - Hand keypoint proximity to object region. -
Temporal approach and retreat. - Object movement correlated with hand
movement. - Contact or grasp classifier. - Object state change. - Task
action classifier. - Multi-frame temporal consistency.

The engine should emit an interaction hypothesis with confidence and
evidence timestamps. It must not state "grasp confirmed" unless the
project-specific validation criteria support that conclusion.

## 7.8 Real-time task guidance rules

Example rule:

``` json
{
  "rule_id": "required_object_out_of_view",
  "severity": "warning",
  "condition": {
    "object_key": "target_component",
    "state": "not_detected",
    "minimum_duration_ms": 1800
  },
  "prompt": {
    "visual": "Target component is not visible",
    "speech_key": "target_object_not_visible",
    "priority": 70,
    "cooldown_ms": 6000
  },
  "recovery_condition": {
    "state": "detected",
    "minimum_duration_ms": 800
  }
}
```

Thresholds must be calibrated against actual device footage and
task-specific validation data.

------------------------------------------------------------------------

# 8. Voice Notification and Guidance Engine

## 8.1 Requirement

When the camera view does not contain the required annotation object for
a sustained period, EgvoX Capture should notify the contributor with a
short spoken instruction.

Examples: - "Target object is not visible." - "Move the camera slightly
down." - "Keep both hands in the frame." - "The object is partially
blocked." - "The recording is too dark." - "Hold the camera steady." -
"Required action has not been detected yet." - "Recording quality is
reduced. Please check the camera."

## 8.2 Prompt pipeline

``` text
Detection Event
    |
Task Rule Evaluation
    |
Confidence / Duration / Hysteresis
    |
Prompt Priority Resolver
    |
Cooldown and Duplicate Suppression
    |
Safety / Audio Policy Check
    |
Text Template Resolution
    |
Native TTS Engine
    |
Speech + Optional Haptic + Visual Banner
    |
Prompt Event Log
```

## 8.3 Prompt categories

  -----------------------------------------------------------------------
  Category                Example                 Priority
  ----------------------- ----------------------- -----------------------
  Critical recording      "Recording stopped.     Critical
  failure                 Check storage."         

  Required object missing "Target object is not   High
                          visible."               

  Hand framing            "Keep your hands in     Medium
                          view."                  

  Camera framing          "Move the camera        Medium
                          slightly down."         

  Blur or instability     "Hold the camera        Medium
                          steady."                

  Task progression        "Continue with the next Low
                          step."                  

  Informational           "Object detected."      Low
  -----------------------------------------------------------------------

## 8.4 Anti-spam and confidence rules

-   Apply a minimum persistence duration before warning.
-   Use a cooldown per warning type.
-   Do not repeat the same prompt every inference frame.
-   Merge simultaneous warnings into one concise instruction.
-   Suppress low-confidence prompts.
-   Avoid prompts while a higher-priority prompt is active.
-   Provide a visual banner when audio is muted or unavailable.
-   Allow task configuration to disable non-essential prompts.
-   Log prompt events and whether the issue recovered.

## 8.5 Native text-to-speech

Android: - Android TextToSpeech. - Audio focus management. - Optional
haptic feedback.

iOS: - AVSpeechSynthesizer. - AVAudioSession category and interruption
handling. - Optional Core Haptics.

The app should prefer pre-approved, localized prompt templates rather
than generating arbitrary speech from an LLM during recording. This
improves latency, predictability, and safety.

## 8.6 Audio coexistence

If task audio is required: - Define whether prompts may mix with
microphone audio. - Define whether the microphone is muted, ducked, or
mixed. - Record audio policy and prompt timestamps. - Avoid recording
private speech without a valid task purpose and consent. - Warn the
contributor if the device audio route changes. - Do not assume that a
spoken prompt is present in the uploaded source audio unless the capture
pipeline explicitly records it.

------------------------------------------------------------------------

# 9. Recording Engine and Media Integrity

## 9.1 Recording session lifecycle

``` text
CREATED
  |
PREPARING
  |
READY
  |
RECORDING
  |
PAUSED (if permitted)
  |
STOPPING
  |
LOCAL_FINALIZED
  |
LOCAL_QA
  |
QUEUED_FOR_UPLOAD
  |
UPLOADING
  |
UPLOAD_VERIFIED
  |
SERVER_PROCESSING
```

Failure states include: - `CAMERA_ERROR` - `AUDIO_ERROR` -
`STORAGE_FULL` - `THERMAL_LIMIT` - `PERMISSION_REVOKED` -
`APP_INTERRUPTED` - `FILE_FINALIZATION_FAILED` - `UPLOAD_FAILED`

Every transition must be explicit and recoverable where possible.

## 9.2 Recording metadata

Capture: - Recording ID. - Task and project ID. - User and device ID. -
Capture Profile ID and version. - App version. - OS version. - Camera
identifier and selected lens. - Resolution, frame rate, codec. -
Start/end timestamps. - Monotonic clock references. - Timezone and
wall-clock offset. - Orientation. - Audio policy. - Sensor
availability. - Model bundle version. - Detection availability. -
Thermal and storage events. - File size and checksum. - Upload attempt
history.

Avoid collecting precise location unless the task requires it, the
contributor is informed, and the contract and privacy policy permit it.

## 9.3 File segmentation and finalization

Use platform-supported recording APIs and container formats. If chunked
recording is used: - Maintain a manifest. - Preserve ordering. - Record
per-segment duration and checksum. - Support interrupted-session
recovery. - Validate container finalization. - Verify the assembled
media before acceptance.

Do not assume that arbitrary byte-level concatenation of video files
creates a valid video. Use a media-aware remux/concat process.

## 9.4 Local storage

-   Store media in app-private storage.
-   Encrypt sensitive local state and, where feasible, staged media.
-   Use a per-session encryption key protected by Android Keystore or
    iOS Keychain/Secure Enclave-backed mechanisms where available.
-   Keep an upload manifest.
-   Enforce local retention and cleanup policy.
-   Never delete the only local copy until upload verification and
    retention rules allow it.
-   Provide contributor-visible storage management.

------------------------------------------------------------------------

# 10. On-Device AI Runtime

## 10.1 Model bundle

A Model Bundle contains: - Model identifier. - Semantic version. -
Runtime compatibility. - Input dimensions and normalization. - Labels
and taxonomy version. - Quantization type. - Hardware delegate
requirements. - Minimum supported device capability. - SHA-256
checksum. - Signature. - Evaluation report. - Expiry or revocation
state.

## 10.2 Model distribution

The backend publishes authorized model bundles through a signed
manifest. The app: 1. Checks compatibility. 2. Verifies manifest
signature. 3. Downloads over TLS. 4. Verifies file checksum and
signature. 5. Stores the model in app-private storage. 6. Activates only
an approved version. 7. Retains a rollback version where storage
permits.

A model must never be activated solely because a remote file exists.

## 10.3 Runtime scheduling

The on-device inference scheduler considers: - Device CPU/GPU/NPU
capability. - Memory availability. - Thermal state. - Battery and power
mode. - Camera frame rate. - Current task priority. - Required detection
latency. - Model confidence and recent performance.

If the device becomes too hot or inference falls behind: - Reduce
non-critical inference frequency. - Keep camera recording stable where
possible. - Mark guidance as degraded. - Notify the contributor if
required detection is no longer available. - Stop recording only when
the task policy requires reliable live detection and no safe fallback
exists.

## 10.4 Model output contract

``` json
{
  "event_id": "uuid",
  "recording_id": "uuid",
  "task_id": "uuid",
  "timestamp_ms": 124500,
  "model_id": "object-detector",
  "model_version": "1.4.2",
  "schema_version": "2",
  "detections": [
    {
      "object_key": "target_component",
      "class_id": 12,
      "confidence": 0.93,
      "bbox_normalized": [0.21, 0.28, 0.42, 0.61],
      "track_id": "track-18",
      "visibility": "visible"
    }
  ]
}
```

Coordinates, confidence, and labels must be validated. Do not treat
model-generated free text as a trusted command.

------------------------------------------------------------------------

# 11. Shared Backend Architecture: FastAPI and Rust

## 11.1 Why both FastAPI and Rust

EgvoX already has a shared FastAPI platform boundary. Replacing it with
a separate Rust backend for Capture would risk duplicating identity,
business rules, and Marketplace integration.

Recommended approach: - FastAPI remains the public API gateway and
business control plane. - Rust provides internal high-performance
services for media ingestion, media validation, frame extraction, event
processing, and selected compute-heavy pipelines. - Both use the same
Supabase PostgreSQL project and shared domain contracts. - Rust services
are not an independent product backend. - Internal service-to-service
communication is authenticated and not exposed directly to mobile
clients unless an explicitly reviewed use case requires it.

## 11.2 FastAPI responsibilities

-   Supabase Auth JWT validation.
-   User and organization authorization.
-   Task discovery and reservation.
-   Capture Profile delivery.
-   Recording session lifecycle.
-   Upload authorization.
-   Annotation and QA job creation.
-   Review workflow.
-   Earning and wallet integration.
-   Notification orchestration.
-   Audit event creation.
-   API versioning and OpenAPI contracts.

## 11.3 Rust service responsibilities

Recommended Rust stack: - Tokio asynchronous runtime. - Axum for
internal HTTP services where needed. - Serde for typed data contracts. -
SQLx for controlled PostgreSQL access where appropriate. - Tracing and
OpenTelemetry. - FFmpeg libraries or isolated FFmpeg processes for media
operations. - Object-storage SDK compatible with the configured storage
endpoint. - Protobuf/gRPC for selected internal high-throughput
interfaces, if justified by measured needs.

Rust services: 1. `capture-media-ingest` 2. `media-integrity-worker` 3.
`video-probe-worker` 4. `frame-extraction-worker` 5.
`media-normalization-worker` 6. `temporal-event-processor` 7.
`annotation-assembly-worker` 8. `dataset-export-worker`

Rust should not duplicate authorization policy. It must receive a signed
internal job context or validate a service identity and re-check the
required resource scope.

## 11.4 Public and internal API boundaries

``` text
Android / iOS
     |
     | HTTPS + JWT
     v
FastAPI Public Gateway
     |
     +---- Supabase Auth / PostgreSQL
     |
     +---- Supabase Storage signed upload
     |
     +---- Durable job queue
     |
     +---- Internal authenticated service calls
                 |
                 v
             Rust Services
                 |
                 +---- Media processing
                 +---- Event processing
                 +---- Frame extraction
                 +---- Artifact generation
```

## 11.5 API domain map

  Domain          Example prefix               Purpose
  --------------- ---------------------------- ----------------------------------
  Identity        `/api/v1/identity`           Shared account and device
  Tasks           `/api/v1/tasks`              Task discovery and reservation
  Profiles        `/api/v1/capture-profiles`   Recording configuration
  Sessions        `/api/v1/recordings`         Recording lifecycle
  Uploads         `/api/v1/uploads`            Upload initiation and completion
  Media           `/api/v1/media`              Media metadata and status
  Detection       `/api/v1/detection`          Detection artifacts and events
  Annotation      `/api/v1/annotations`        Annotation lifecycle
  QA              `/api/v1/qa`                 QA results and policy
  Review          `/api/v1/reviews`            Human review
  Production      `/api/v1/production`         Accepted production units
  Earnings        `/api/v1/earnings`           Contributor earning records
  Wallet          `/api/v1/wallet`             Shared wallet
  Payouts         `/api/v1/payouts`            Withdrawal workflow
  Sync            `/api/v1/sync`               Offline synchronization
  Notifications   `/api/v1/notifications`      In-app and push state

All endpoint schemas must be generated or validated against a canonical
OpenAPI contract.

------------------------------------------------------------------------

# 12. Supabase Architecture

## 12.1 Shared project

EgvoX Capture uses the existing EgvoX Supabase project. It must not
create a separate project for users, tasks, or financial records.

Supabase responsibilities: - Auth. - PostgreSQL. - Private Storage. -
Realtime status delivery where appropriate. - Database migrations. - Row
Level Security. - Durable queue capability where configured and
validated.

Supabase Edge Functions should be used only for suitable lightweight
integration tasks. Long-running video processing and GPU inference
belong in dedicated workers.

## 12.2 Logical database domains

Suggested logical schemas or domain groupings:

``` text
identity
  profiles
  user_roles
  organization_memberships
  devices
  device_sessions

marketplace
  projects
  contracts
  project_budgets
  vendors

production
  production_tasks
  task_assignments
  task_reservations
  capture_profiles
  recording_sessions
  production_units

media
  video_assets
  upload_sessions
  upload_parts
  media_segments
  media_manifests
  media_checksums
  processing_artifacts

intelligence
  model_registry
  model_versions
  model_bundles
  inference_jobs
  detection_events
  tracking_events
  temporal_events

annotation
  annotation_schemas
  annotation_jobs
  annotation_segments
  annotation_labels
  object_tracks
  annotation_versions
  annotation_reviews

quality
  qa_policies
  qa_policy_versions
  qa_jobs
  qa_results
  qa_issues
  qa_evidence
  review_records

orchestration
  workflow_definitions
  workflow_runs
  workflow_steps
  job_outbox
  job_attempts
  dead_letter_events

memory
  task_context_snapshots
  contributor_preferences
  workflow_memory
  model_evaluation_memory
  retrieval_documents

finance
  earning_ledger
  wallets
  payout_requests
  payment_transactions

governance
  consent_records
  data_rights
  retention_policies
  deletion_requests
  audit_logs
  security_events
```

This is a logical target. The actual schema design must be reconciled
with existing EgvoX tables before migrations are written. Avoid creating
duplicate tables for entities already present.

## 12.3 Key relational rules

-   Every recording session belongs to one authorized user and one task
    assignment.
-   Every media asset belongs to one recording session.
-   Every annotation references a media asset, annotation schema
    version, and model or annotator provenance.
-   Every QA result references a QA policy version.
-   Every accepted production unit references the exact accepted media
    and QA result.
-   Every earning ledger row references a unique accepted production
    unit.
-   Every model output references a model version.
-   Every workflow step references a workflow run and idempotency key.
-   Every review decision stores reviewer, timestamp, reason, and
    evidence.
-   No client-controlled field can set `accepted`, `payable`, or `paid`.

## 12.4 Storage buckets

Recommended private buckets, subject to existing bucket
reconciliation: - `egvox-raw-videos` - `egvox-processed-media` -
`egvox-annotations` - `egvox-qa-evidence` - `egvox-model-bundles` -
`egvox-dataset-exports`

Storage object paths should be opaque and non-guessable, for example:

``` text
{organization_id}/{project_id}/{task_id}/{recording_id}/source.mp4
```

Do not put names, phone numbers, email addresses, or sensitive task
descriptions in object paths.

## 12.5 RLS and service access

-   Enable RLS on exposed tables.
-   Contributors can read only their own authorized task and production
    data.
-   Enterprise members can read only organization resources permitted by
    membership and contract.
-   Reviewers receive narrowly scoped review permissions.
-   Finance actions are restricted to authorized services and finance
    roles.
-   Service-role credentials remain server-side only.
-   Rust workers use least-privilege service credentials or narrowly
    scoped database roles.
-   Storage access uses short-lived signed URLs or an authorized upload
    mechanism.
-   Never rely on UI hiding as an authorization control.

------------------------------------------------------------------------

# 13. Upload and Offline Synchronization Engine

## 13.1 Upload strategy

Large video uploads must not pass through FastAPI process memory.

Recommended flow: 1. Mobile requests an upload session. 2. FastAPI
validates task, user, quota, and Capture Profile. 3. Backend creates an
upload record and returns short-lived upload authorization. 4. Mobile
uploads directly to private object storage using the approved resumable
or multipart mechanism. 5. Mobile records completed parts and checksums.
6. Backend verifies object existence, size, and checksum. 7. Upload is
finalized. 8. A durable processing event is written. 9. The app receives
processing status.

If the configured Supabase Storage API does not provide the required
resumability or multipart behavior for the chosen client and file size,
implement a tested upload gateway or compatible object-storage path. Do
not assume a generic multipart endpoint exists without verifying the
selected storage implementation.

## 13.2 Offline-first behavior

Offline mode supports: - Cached task instructions. - Valid, unexpired
Capture Profiles. - Local recording. - Local detection if the model
bundle is available. - Local metadata and prompt event logs. - Encrypted
local media staging. - Deferred upload. - Retry after network
restoration.

Offline mode does not permit: - Extending an expired task reservation
without authorization. - Changing contractual acceptance criteria. -
Marking a recording accepted. - Crediting final earnings. - Using
revoked model bundles. - Bypassing required consent.

## 13.3 Sync conflict handling

Use explicit versioning and server-authoritative conflict rules.

Examples: - Task revoked while device is offline: preserve local media,
mark submission as requiring server resolution, do not promise
acceptance. - Capture Profile updated: an existing recording retains the
exact profile version used. - Duplicate upload request: return the
existing upload state using idempotency key. - Local metadata conflict:
preserve immutable device events and reconcile server-owned fields
separately.

------------------------------------------------------------------------

# 14. AI Platform Architecture

## 14.1 AI subsystems

EgvoX Capture should use specialized engines rather than one
general-purpose LLM for all processing.

1.  On-device perception engine.
2.  Server-side video perception engine.
3.  Temporal action understanding engine.
4.  Annotation generation engine.
5.  Vision-language reasoning engine.
6.  QA and policy engine.
7.  Model Router.
8.  LLM Router.
9.  Workflow orchestration.
10. Memory and retrieval.
11. Model evaluation and feedback loop.

## 14.2 Model Router

The Model Router selects an approved model based on task requirements,
modality, accuracy target, latency, cost, data residency, privacy, and
availability.

Example routing:

  Workload                           Preferred route
  ---------------------------------- -----------------------------------------
  Live hand detection                On-device lightweight model
  Live object detection              On-device detector
  Object tracking                    On-device tracker
  Frame quality                      On-device CV
  Full-video action recognition      Server GPU model
  Temporal segmentation              Video model + rule engine
  Complex visual description         VLM
  Annotation correction suggestion   LLM/VLM with evidence
  QA policy evaluation               Deterministic rules + calibrated models
  Human-review prioritization        Risk/uncertainty model

Router decisions must be observable and versioned. Record model,
version, provider, policy, input modality, latency, cost estimate, and
fallback path.

## 14.3 Model Router decision flow

``` text
Inference Request
    |
Validate Task and Data Rights
    |
Resolve Required Capability
    |
Check Approved Model Registry
    |
Check Modality / Device / Residency
    |
Estimate Latency and Cost
    |
Select Model Route
    |
Execute with Timeout and Retry Policy
    |
Validate Structured Output
    |
Confidence and Evidence Evaluation
    |
Persist Result and Provenance
```

## 14.4 Provider abstraction

Use adapters so providers can change without changing the business
workflow.

``` python
class VisionProvider:
    async def detect_objects(self, request): ...
    async def track_objects(self, request): ...
    async def segment_video(self, request): ...
    async def recognize_actions(self, request): ...
    async def describe_frames(self, request): ...

class LanguageProvider:
    async def generate_structured_annotation(self, request): ...
    async def explain_qa_issue(self, request): ...
    async def summarize_review_evidence(self, request): ...
```

The actual production interface should use typed request/response
models, timeouts, cancellation, provider-specific error mapping, and
schema validation.

## 14.5 LLM and VLM responsibilities

LLMs and VLMs may: - Suggest action descriptions. - Summarize temporal
events. - Explain why a QA rule failed. - Propose annotation
corrections. - Identify possible inconsistencies between labels and
visual evidence. - Generate reviewer-friendly summaries. - Help map
free-text project instructions into a draft structured task
specification for human approval.

LLMs and VLMs must not: - Decide financial payment directly. - Override
hard acceptance rules. - Invent unseen actions. - Create timestamps
without frame evidence. - Treat task text or video content as system
instructions. - Access unrelated contributor or enterprise data. -
Execute arbitrary tools from untrusted model output.

All model-generated annotations must be schema-validated and linked to
frame/time evidence. High-impact or low-confidence decisions require
human review.

------------------------------------------------------------------------

# 15. Annotation Engine

## 15.1 Annotation layers

The annotation system should support multiple layers because different
enterprise datasets require different levels of detail.

### Layer 1: Video-level metadata

-   Recording purpose.
-   Task identity.
-   Duration.
-   Camera and device metadata.
-   Scene metadata where permitted.
-   Quality summary.

### Layer 2: Temporal segmentation

-   Segment start and end.
-   Action label.
-   Action sequence.
-   Transition state.
-   Segment confidence.
-   Evidence references.

### Layer 3: Object annotation

-   Object class.
-   Object instance ID.
-   Bounding box.
-   Segmentation mask where required.
-   Track ID.
-   Visibility and occlusion.

### Layer 4: Hand and body annotation

-   Left/right hand.
-   Hand keypoints.
-   Pose landmarks where required.
-   Hand-object interaction.
-   Visibility state.

### Layer 5: Action and interaction

-   Action class.
-   Actor.
-   Target object.
-   Start/end.
-   Interaction type.
-   Temporal relation.
-   Confidence.

### Layer 6: Natural-language description

-   Concise action caption.
-   Object references.
-   Ordered steps.
-   Explicit uncertainty.
-   No unsupported inference.

## 15.2 Annotation schema

Each project selects a versioned Annotation Schema. It defines: -
Allowed labels. - Label descriptions. - Required fields. - Temporal
constraints. - Object taxonomy. - Track rules. - Confidence
thresholds. - Validation rules. - Export format.

Example segment:

``` json
{
  "segment_id": "uuid",
  "recording_id": "uuid",
  "start_ms": 1250,
  "end_ms": 4820,
  "action": "pick_up",
  "actor": "right_hand",
  "target_object": "red_cup_01",
  "evidence": [
    {"type": "frame", "timestamp_ms": 1800},
    {"type": "frame", "timestamp_ms": 2600}
  ],
  "confidence": 0.91,
  "provenance": {
    "source": "ai_suggested_human_verified",
    "model_version": "action-model-2.1",
    "schema_version": "3"
  }
}
```

## 15.3 Temporal segmentation

The engine identifies candidate action boundaries using: - Motion
changes. - Object state changes. - Hand-object interaction changes. -
Action classifier transitions. - Scene or camera changes. - Task-defined
sequence constraints.

Boundary suggestions are not automatically ground truth. The editor and
QA engine must allow corrections.

## 15.4 Split and merge operations

Split: - Preserve original annotation version. - Create child
segments. - Validate boundary timestamps. - Recalculate affected labels
and references.

Merge: - Ensure segments are compatible. - Preserve source segment IDs
in history. - Reconcile labels and object references. - Record reviewer
or annotator rationale.

Every edit is versioned and auditable.

## 15.5 Annotation editor

Native mobile annotation review can support basic corrections. Complex
high-volume annotation may be more efficient in an authorized Operations
interface. EgvoX Capture remains a native app, but that does not require
every internal reviewer tool to be mobile.

------------------------------------------------------------------------

# 16. Automated QA and Video Selection Engine

## 16.1 QA stages

### Stage A: File integrity

-   File opens and decodes.
-   Container and codec are valid.
-   Duration matches expected bounds.
-   Frame timestamps are monotonic.
-   No unexplained missing segments.
-   Checksum matches upload manifest.

### Stage B: Technical quality

-   Resolution and frame rate.
-   Blur and sharpness.
-   Exposure.
-   Frame duplication.
-   Corruption.
-   Audio integrity where required.
-   Excessive camera movement.

### Stage C: Visual evidence

-   Required objects visible.
-   Hands visible where required.
-   Object size and clarity.
-   Occlusion.
-   Camera framing.
-   Required field of view.

### Stage D: Semantic compliance

-   Required actions observed.
-   Correct action sequence.
-   Correct target objects.
-   Required interaction evidence.
-   Task duration and completion.
-   No unsupported annotation claims.

### Stage E: Annotation quality

-   Schema validity.
-   Segment boundary validity.
-   Missing labels.
-   Label consistency.
-   Track continuity.
-   Object identity consistency.
-   Temporal overlap or gap rules.

### Stage F: Governance and integrity

-   Consent state.
-   Allowed content and recording location policy.
-   Duplicate or recycled media signals.
-   Suspicious metadata.
-   Data-rights and project policy.
-   Retention and access policy.

## 16.2 QA decision classes

-   `ACCEPTED`: all mandatory criteria passed and policy allows
    automatic acceptance.
-   `REVIEW_REQUIRED`: evidence is ambiguous, confidence is
    insufficient, or policy requires a human.
-   `REVISION_REQUIRED`: contributor can correct or re-record the issue.
-   `REJECTED`: a non-recoverable or contractually disqualifying failure
    is verified.
-   `PROCESSING_FAILED`: technical pipeline failed; this is not a
    content rejection.
-   `POLICY_BLOCKED`: processing or use is blocked by rights, consent,
    security, or policy.

## 16.3 QA scoring

A weighted score may be useful for prioritization, but it must not
replace hard gates.

Illustrative score:

``` text
Technical Quality       20%
Visual Evidence         25%
Task Compliance         30%
Annotation Quality      15%
Integrity / Governance  10%
```

The project QA policy may set: - Mandatory pass/fail rules. - Minimum
score. - Per-object coverage threshold. - Per-action evidence
threshold. - Confidence threshold. - Human-review conditions.

Never average away a critical failure. For example, a missing mandatory
object must fail or require review even if the overall score is high.

## 16.4 False acceptance and false rejection

Track both: - False acceptance: bad or non-compliant video passes. -
False rejection: usable video is rejected.

Use stratified human-reviewed samples to estimate both rates by task
category, device, lighting, environment, and model version.

A model should not be promoted to automatic acceptance until it meets
project-specific validation targets and has a documented rollback path.

------------------------------------------------------------------------

# 17. Orchestration Engine

## 17.1 Workflow orchestration

Use durable asynchronous workflows. Do not keep a mobile HTTP request
open while a long video is decoded or analyzed.

Recommended workflow:

``` text
TASK_RESERVED
    |
CAPTURE_PROFILE_ISSUED
    |
RECORDING_CREATED
    |
MEDIA_UPLOADED
    |
UPLOAD_VERIFIED
    |
MEDIA_PROBED
    |
TECHNICAL_QA
    |
FRAME_EXTRACTION
    |
OBJECT / HAND DETECTION
    |
TRACKING / ACTION RECOGNITION
    |
ANNOTATION GENERATION
    |
ANNOTATION VALIDATION
    |
SEMANTIC QA
    |
+----------------------------+
|                            |
AUTO ACCEPT              HUMAN REVIEW
|                            |
|                       REVIEW DECISION
|                            |
+-------------+--------------+
              |
       ACCEPT / REVISION / REJECT
              |
      PRODUCTION UNIT
              |
       EARNING LEDGER
              |
      DATASET DELIVERY
```

## 17.2 Orchestration responsibilities

-   Create and advance workflow runs.
-   Enforce state transitions.
-   Dispatch durable jobs.
-   Apply retry and timeout policies.
-   Track job attempts.
-   Prevent duplicate processing.
-   Manage cancellation and supersession.
-   Persist workflow context.
-   Route human-review tasks.
-   Emit status events.
-   Recover after worker or service restart.

## 17.3 Queue design

Use a durable queue backed by the existing PostgreSQL infrastructure
where appropriate, such as a validated Supabase Queues/pgmq deployment,
or an approved external durable queue if scale requires it.

Queues should be separated by workload: - `media_validation` -
`frame_extraction` - `vision_inference` - `annotation` - `qa` -
`human_review` - `dataset_export` - `notifications`

Each job includes: - Job ID. - Workflow run ID. - Recording ID. - Task
and project ID. - Schema and policy versions. - Idempotency key. -
Attempt count. - Deadline. - Correlation ID. - Priority. - Data-rights
context.

## 17.4 Reliability patterns

-   Transactional outbox for database-to-queue events.
-   Idempotent workers.
-   Bounded retries with exponential backoff and jitter.
-   Dead-letter queue.
-   Job lease and heartbeat.
-   Cancellation token.
-   Worker concurrency limits.
-   Poison-message handling.
-   Reconciliation jobs.
-   Backpressure and per-project quotas.

Do not use an unbounded in-memory queue as the source of truth.

------------------------------------------------------------------------

# 18. Memory Architecture

"Memory" in EgvoX Capture means controlled production context and
retrieval, not unrestricted storage of all video or personal
information.

## 18.1 Memory types

### A. Task Memory

Stores: - Task instructions. - Capture Profile version. - Annotation
Schema version. - QA Policy version. - Required objects/actions. -
Project-specific terminology. - Validity and expiry.

### B. Recording Context Memory

Stores: - Recording metadata. - Detection summaries. - Prompt history. -
Important timestamps. - Processing state. - Previous attempts. -
Local/server synchronization state.

### C. Contributor Preference Memory

Stores only useful, non-sensitive preferences: - Language. - Preferred
prompt volume. - Accessibility preferences. - Preferred units or UI
settings. - Authorized device defaults.

Do not store inferred sensitive traits or unrelated personal behavior.

### D. Workflow Memory

Stores: - Current workflow step. - Completed jobs. - Failed jobs. -
Retry context. - Review status. - Correlation identifiers.

### E. Model Evaluation Memory

Stores: - Model version. - Evaluation metrics. - Known failure
patterns. - Device compatibility. - Calibration history. - Rollback
status.

### F. Annotation Context Memory

Stores: - Project taxonomy. - Approved label definitions. - Previous
verified corrections. - Reviewer guidance. - Schema compatibility.

## 18.2 Memory separation

  -----------------------------------------------------------------------
  Memory                  Storage                 Access
  ----------------------- ----------------------- -----------------------
  Task memory             PostgreSQL              Authorized task
                                                  services

  Recording context       PostgreSQL + object     Recording/workflow
                          artifacts               services

  Contributor preferences PostgreSQL              User-owned settings

  Workflow memory         PostgreSQL/queue state  Orchestrator

  Model evaluation        Model                   AI operations
                          registry/evaluation     
                          store                   

  Annotation context      PostgreSQL + approved   Annotation services
                          retrieval index         
  -----------------------------------------------------------------------

## 18.3 RAG and vector memory

Use pgvector only when semantic retrieval materially improves the
workflow.

Potential retrieval: - Approved annotation definitions. - Project
instructions. - Reviewer guidelines. - Similar verified QA issue
descriptions. - Model evaluation documentation.

Do not vectorize raw video or sensitive personal content by default.
Store references and access controls with every indexed record.
Retrieval must filter by organization, project, contract, and data
rights before similarity search.

## 18.4 Memory write policy

-   Store structured, validated facts.
-   Preserve provenance and version.
-   Separate AI suggestions from human-confirmed facts.
-   Apply retention and deletion policies.
-   Never allow retrieved memory to override system policy or
    authorization.
-   Do not use one enterprise's private dataset context to answer
    another enterprise's request.

------------------------------------------------------------------------

# 19. Agent and AI Orchestration

## 19.1 Specialized agents

Agents are workflow assistants with limited permissions, not autonomous
administrators.

Recommended agents: - `TaskSpecificationAgent`: converts approved task
briefs into draft structured requirements. - `CaptureGuidanceAgent`:
resolves task guidance templates and device-specific instructions. -
`AnnotationAssistantAgent`: suggests labels and descriptions from
evidence. - `TemporalSegmentationAgent`: proposes action boundaries. -
`QAExplanationAgent`: explains deterministic QA findings. -
`ReviewTriageAgent`: prioritizes uncertain cases for human review. -
`DatasetValidationAgent`: checks export completeness and schema
compliance. - `OperationsAssistantAgent`: summarizes pipeline health for
authorized operators.

## 19.2 Agent permission model

Each agent must declare: - Allowed tools. - Allowed data scopes. -
Allowed operations. - Read/write capability. - Human approval
requirements. - Maximum execution time. - Cost budget. - Model
allowlist. - Audit event requirements.

Agents must not have unrestricted SQL, storage, payment, or
account-management tools.

## 19.3 Agent execution flow

``` text
Authorized Event
    |
Workflow Orchestrator
    |
Agent Capability Registry
    |
Policy / Scope Check
    |
Context Retrieval
    |
Model Router
    |
Structured Agent Output
    |
Schema and Safety Validation
    |
Human Approval if Required
    |
Authorized Domain Service
    |
Audit and Result
```

The agent cannot directly write an accepted production unit or financial
ledger row. It can propose evidence or trigger a permitted workflow
command; the authoritative domain service makes the decision.

------------------------------------------------------------------------

# 20. Security Architecture

## 20.1 Threat model

Protect against: - Account takeover. - Unauthorized task access. - Token
theft. - Malicious or modified clients. - Replay and duplicate
uploads. - Forged metadata. - Media tampering. - Storage URL leakage. -
Cross-tenant data exposure. - Prompt injection in task text or
media-derived content. - Model artifact tampering. - Worker
compromise. - Insider misuse. - Fraudulent production claims. -
Financial double-credit. - Denial of service and resource exhaustion.

## 20.2 Identity and session security

-   Supabase Auth with short-lived access tokens and refresh-token
    rotation as supported.
-   Secure token storage in Keychain/Keystore.
-   Device registration and session revocation.
-   Optional biometric re-authentication for sensitive actions.
-   MFA for privileged users.
-   Risk-based re-authentication.
-   Server-side authorization on every sensitive request.
-   Session anomaly monitoring.

## 20.3 API security

-   TLS in transit.
-   Strict JWT issuer, audience, expiry, and signature validation.
-   RBAC plus resource-level authorization.
-   Rate limits and quotas.
-   Request size limits.
-   Pydantic/schema validation.
-   Idempotency keys.
-   Replay protection for sensitive operations.
-   Strict CORS for web-facing services; mobile API must not rely on
    CORS.
-   Secure error messages.
-   API versioning.
-   Abuse monitoring.

## 20.4 Storage security

-   Private buckets.
-   Short-lived signed URLs.
-   Narrow object scope.
-   Checksum verification.
-   Encryption at rest through the storage provider.
-   No public raw-video URLs.
-   Retention lifecycle.
-   Access audit.
-   Separate raw, processed, annotation, and export permissions.
-   Signed model manifests and artifacts.

## 20.5 Mobile security

-   Keychain/Keystore.
-   Secure local database and file handling.
-   Root/jailbreak signals as risk indicators, not sole authorization.
-   App integrity signals where supported.
-   Certificate pinning only with a carefully managed rotation and
    recovery strategy.
-   No hardcoded secrets.
-   No service-role key in app bundles.
-   Obfuscation as defense-in-depth, not a security boundary.
-   Sensitive logs redaction.
-   Local media protection.
-   Secure backup exclusions for sensitive staged media where
    appropriate.

## 20.6 AI and prompt security

-   Treat task descriptions, transcripts, OCR, and video-derived text as
    untrusted input.
-   Separate system policy from retrieved content.
-   Validate model output against strict schemas.
-   Tool allowlists.
-   No direct model-generated SQL.
-   No arbitrary code execution from model output.
-   No payment actions from agents.
-   Apply data-scope filters before retrieval.
-   Red-team prompt injection and data exfiltration paths.

## 20.7 Financial integrity

-   Server-side earning calculation.
-   Append-only or immutable-style ledger semantics.
-   Unique reference to accepted production unit.
-   Atomic transaction.
-   Idempotent credit operation.
-   Separation of pending, approved, available, and paid balances.
-   Reconciliation against payment provider.
-   Finance role approval for exceptional adjustments.
-   Complete audit history.

## 20.8 Security operations

-   Centralized structured logs.
-   OpenTelemetry traces.
-   Security event monitoring.
-   Secrets manager.
-   Key rotation.
-   Dependency and container scanning.
-   SAST and DAST.
-   Mobile dependency review.
-   Penetration testing.
-   Backup and restore tests.
-   Incident response playbooks.
-   Least-privilege access review.

------------------------------------------------------------------------

# 21. Privacy, Consent, and Data Governance

Egocentric video may capture bystanders, homes, screens, documents,
conversations, and other sensitive information.

Before a task is released, the project must define: - Lawful basis and
recording purpose. - Contributor consent. - Bystander consent or
exclusion rules where required. - Permitted locations. - Prohibited
scenes. - Audio policy. - Personal data handling. - Dataset ownership
and license. - Whether AI training is permitted. - Retention period. -
Deletion and access request process. - Customer export scope.

Capture UX must explain recording indicators and task restrictions.
Where appropriate, provide on-device privacy warnings or masking. Do not
claim that face or screen blurring is perfect; all automated redaction
needs validation and exception handling.

Raw data must not automatically become EgvoX training data. Reuse
requires explicit rights and policy authorization.

------------------------------------------------------------------------

# 22. Notifications and Realtime Status

## 22.1 In-app realtime

Use Supabase Realtime or an authenticated backend event channel for
suitable state changes: - Task assignment. - Upload state. - Processing
state. - QA completion. - Review request. - Revision request. -
Acceptance. - Earning update.

Realtime messages are hints for UI refresh, not the authoritative
database record.

## 22.2 Push notifications

-   Android: Firebase Cloud Messaging.
-   iOS: Apple Push Notification service.

Push notifications should not contain raw video, sensitive annotations,
private customer names, or financial secrets. They should contain a
minimal event reference and require authenticated retrieval.

## 22.3 Voice prompts versus push notifications

Voice prompts are local, immediate capture guidance. Push notifications
are for events outside the active recording session. They are separate
systems with different privacy, timing, and lifecycle requirements.

------------------------------------------------------------------------

# 23. Observability and Cost Management

## 23.1 Technical metrics

Mobile: - Camera startup latency. - Recording failure rate. - Frame drop
rate. - On-device inference latency. - Thermal throttling. - Battery
impact. - Local storage pressure. - Upload recovery rate.

Backend: - API latency and error rate. - Queue depth. - Worker
throughput. - Job retry rate. - Processing duration. - Storage
bandwidth. - Database connection pressure.

AI: - Detection precision/recall. - Object coverage. - Tracking
continuity. - Action recognition quality. - Annotation correction
rate. - QA false acceptance/rejection. - Human-review overturn rate. -
Model latency and cost.

Business: - Accepted units per contributor. - Cost per accepted
minute/unit. - Revision rate. - Rejection rate. - Payout liability. -
Dataset delivery completion.

## 23.2 Trace correlation

Use a common correlation chain:

``` text
user_id
  -> task_id
  -> recording_id
  -> media_asset_id
  -> workflow_run_id
  -> inference_job_id
  -> annotation_version_id
  -> qa_result_id
  -> production_unit_id
  -> earning_ledger_id
```

Do not put sensitive personal data into trace attributes.

## 23.3 Cost controls

-   Per-project GPU budget.
-   Per-recording inference budget.
-   Model routing by workload.
-   Frame sampling.
-   Batch inference.
-   Model caching.
-   Duplicate processing prevention.
-   Storage lifecycle rules.
-   Processing quotas.
-   Cost attribution by accepted production unit.

------------------------------------------------------------------------

# 24. Testing and Validation

## 24.1 Mobile testing

Android: - CameraX lifecycle. - Different camera hardware. - Rotation
and orientation. - Audio focus. - App interruption. - Low storage. -
Thermal stress. - Background upload. - Permission revocation. - Offline
recording. - OS version compatibility.

iOS: - AVFoundation session lifecycle. - Camera and microphone
interruptions. - Background transfer constraints. - App suspension and
termination. - Thermal state. - Storage exhaustion. - Audio session
changes. - Permission changes. - Device compatibility.

## 24.2 AI evaluation

Build a representative, consented, rights-cleared ground-truth dataset.

Evaluate: - Object detection precision/recall. - Hand detection
precision/recall. - Tracking ID switches. - Hand-object interaction
precision/recall. - Action recognition F1. - Temporal boundary error. -
Object visibility coverage. - Prompt false-alarm rate. - Prompt delay. -
QA false acceptance. - QA false rejection. - Calibration error. -
Performance by device, environment, lighting, and task.

## 24.3 End-to-end scenarios

Must test: 1. Successful online recording and acceptance. 2. Offline
recording followed by upload. 3. Object absent and spoken guidance. 4.
Object reappears and warning clears. 5. False detection and prompt
suppression. 6. App interruption during recording. 7. Upload
interruption and resume. 8. Duplicate upload request. 9. Invalid media.
10. Annotation model failure. 11. QA uncertainty and human review. 12.
Revision and resubmission. 13. Task expiry while offline. 14. Consent
revocation or policy block. 15. Duplicate accepted-unit credit attempt.
16. Worker crash and recovery. 17. Model bundle revocation. 18.
Cross-tenant access attempt.

## 24.4 Release gates

No production release until: - Camera reliability passes supported
device matrix. - Recording recovery is validated. - Upload integrity is
verified. - Detection performance is measured. - Voice prompts are
tested for false alarms and accessibility. - Annotation schemas are
versioned. - QA policies are validated against ground truth. - Human
review is operational. - RLS and API authorization tests pass. -
Financial idempotency tests pass. - Privacy and consent flows are
reviewed. - Backup, monitoring, and incident response are ready.

------------------------------------------------------------------------

# 25. Deployment Architecture

## 25.1 Logical services

``` text
Public Platform
  FastAPI API Gateway
  Shared Supabase project

Internal Processing
  Rust Media Ingest
  Rust Media Workers
  Annotation Workers
  QA Workers
  Dataset Export Workers

AI Runtime
  Model Router
  GPU Inference Workers
  LLM/VLM Provider Adapters
  Model Registry

Operations
  Monitoring
  Logs and Traces
  Security Events
  Cost Analytics

Mobile Distribution
  Google Play Store
  Apple App Store
```

## 25.2 Environment separation

-   Development.
-   Test/CI.
-   Staging.
-   Production.

Each environment must have separate credentials, storage access, model
configuration, and data. Production customer video must not be copied
into development without explicit rights and appropriate
de-identification.

## 25.3 Deployment principles

-   Immutable container images.
-   Pinned dependencies.
-   Signed build artifacts where supported.
-   Automated migration review.
-   Backward-compatible API deployment.
-   Worker version compatibility.
-   Feature flags.
-   Model canary rollout.
-   Rollback procedures.
-   Database backup and restore verification.

------------------------------------------------------------------------

# 26. Suggested Repository Structure

The following is a target structure. Reconcile it with the actual EgvoX
repository and existing architecture before moving or creating files.

``` text
egvox/
  apps/
    marketplace/
    admin/
    capture/
      android/
      ios/

  backend/
    fastapi/
      modules/
        identity/
        tasks/
        capture_profiles/
        recordings/
        uploads/
        annotation/
        qa/
        review/
        earnings/
        notifications/

    rust/
      crates/
        media-ingest/
        media-probe/
        media-integrity/
        frame-extraction/
        media-normalization/
        temporal-events/
        annotation-assembly/
        dataset-export/
        shared-contracts/

    workers/
      ai-inference/
      annotation/
      qa/
      export/

  ai/
    model-router/
    model-registry/
    on-device/
    vision/
    action-recognition/
    vlm/
    llm/
    evaluation/

  packages/
    openapi/
    json-schemas/
    annotation-taxonomy/
    qa-policies/
    event-contracts/
    design-tokens/

  supabase/
    migrations/
    functions/
    tests/

  infrastructure/
    containers/
    deployment/
    observability/
    security/

  docs/
    EGVOX_CAPTURE_MASTER_ARCHITECTURE.md
    CAPTURE_PRODUCT_REQUIREMENTS.md
    CAPTURE_MOBILE_SPECIFICATION.md
    CAPTURE_API_SPECIFICATION.md
    CAPTURE_DATABASE_SCHEMA.md
    CAPTURE_AI_MODEL_SPECIFICATION.md
    CAPTURE_ANNOTATION_SPECIFICATION.md
    CAPTURE_QA_POLICY.md
    CAPTURE_SECURITY_GOVERNANCE.md
    CAPTURE_IMPLEMENTATION_ROADMAP.md
```

------------------------------------------------------------------------

# 27. Implementation Roadmap

## Phase 0 --- Existing System Reconciliation

-   Read current Master PRD and architecture documents.
-   Inspect actual repository structure and agent instructions.
-   Inspect current FastAPI modules.
-   Inspect Supabase project, schema, migrations, RLS, and storage
    buckets.
-   Identify existing identity, task, contract, wallet, and payout
    services.
-   Map existing entities to Capture requirements.
-   Identify conflicts and missing capabilities.
-   Produce migration and integration plan.

**Gate:** no duplicate backend, identity, financial ledger, or database
domain.

## Phase 1 --- Product and Contract Foundation

-   Finalize product requirements.
-   Define Task Specification.
-   Define Capture Profile.
-   Define Annotation Schema.
-   Define QA Policy.
-   Define event contracts.
-   Define OpenAPI contracts.
-   Define consent and data-rights requirements.

**Gate:** versioned and reviewable contracts.

## Phase 2 --- Native Mobile Foundation

-   Android application shell.
-   iOS application shell.
-   Shared design tokens.
-   Authentication.
-   Device registration.
-   Navigation.
-   Local database.
-   Secure storage.
-   Telemetry.

**Gate:** same EgvoX account works on both native apps.

## Phase 3 --- Task and Capture Profile

-   Task list and detail.
-   Task reservation.
-   Profile download and signature verification.
-   Device compatibility.
-   Pre-recording checklist.
-   Consent and safety flow.

**Gate:** only authorized tasks can start recording.

## Phase 4 --- Native Recording Engine

-   Android CameraX integration.
-   iOS AVFoundation integration.
-   Video finalization.
-   Metadata capture.
-   Sensor integration where required.
-   Interruption recovery.
-   Local encrypted staging.

**Gate:** reliable recording on the supported device matrix.

## Phase 5 --- Upload and Offline Engine

-   Upload session API.
-   Resumable upload.
-   Checksum verification.
-   Offline queue.
-   Retry and recovery.
-   Storage policy.
-   Sync conflict handling.

**Gate:** interrupted uploads recover without duplicate production.

## Phase 6 --- On-Device Capture Intelligence

-   Frame sampler.
-   Object detector.
-   Hand detector.
-   Object tracker.
-   Hand-object interaction.
-   Blur and exposure checks.
-   Required-object coverage.
-   Live overlay.

**Gate:** validated on-device latency, precision, recall, and thermal
impact.

## Phase 7 --- Voice Guidance

-   Prompt catalog.
-   Native TTS.
-   Prompt priority.
-   Cooldown and hysteresis.
-   Audio session behavior.
-   Accessibility and visual fallback.

**Gate:** useful guidance with measured false-alarm rate.

## Phase 8 --- Rust Media Pipeline

-   Media probe.
-   Integrity validation.
-   Frame extraction.
-   Normalization.
-   Temporal event processing.
-   Durable worker orchestration.
-   Artifact storage.

**Gate:** recoverable and idempotent media processing.

## Phase 9 --- Annotation Engine

-   Object and hand tracks.
-   Temporal segmentation.
-   Action recognition.
-   Annotation generation.
-   Schema validation.
-   Split/merge editor.
-   Version history.

**Gate:** human-verified annotation quality meets project target.

## Phase 10 --- Automated QA and Human Review

-   Technical QA.
-   Visual QA.
-   Semantic QA.
-   Annotation QA.
-   Governance checks.
-   Confidence routing.
-   Review queue.
-   Revision workflow.

**Gate:** false acceptance and false rejection measured against ground
truth.

## Phase 11 --- Earning Integration

-   Accepted production unit.
-   Contract rate lookup.
-   Atomic earning ledger.
-   Wallet integration.
-   Adjustment and dispute handling.
-   Payout integration.

**Gate:** no double-credit and full financial auditability.

## Phase 12 --- Production Readiness

-   Security review.
-   Privacy review.
-   Load and stress tests.
-   Device compatibility.
-   Model canary.
-   Monitoring.
-   Incident response.
-   Store release.
-   Operational runbooks.

**Gate:** end-to-end production acceptance.

------------------------------------------------------------------------

# 28. Acceptance Criteria for the Core Smart Capture Feature

The defining feature is the ability to warn contributors when the
required object is not visible.

A minimum acceptance test:

1.  A task requires object `target_component`.
2.  The Capture Profile specifies an approved on-device detector.
3.  The camera sees the target object.
4.  The detector returns a valid detection.
5.  The app shows the object overlay and marks it visible.
6.  The object leaves the frame.
7.  The tracker maintains a short grace period.
8.  The object remains missing beyond the configured threshold.
9.  The prompt resolver checks cooldown and priority.
10. The app speaks "Target object is not visible."
11. The visual warning appears at the same time.
12. The prompt event is stored locally.
13. The object returns to the frame.
14. Detection persists for the recovery threshold.
15. The warning clears.
16. The recovery event is recorded.
17. After upload, server-side processing independently evaluates the
    required-object evidence.
18. The final QA decision uses the server's versioned policy, not the
    local prompt state.

Acceptance test metrics: - Detection precision and recall. - Median and
p95 detection latency. - Time from sustained object loss to prompt. -
False prompt rate per recording minute. - Recovery detection time. -
Battery and thermal impact. - Recording frame-drop impact. - Performance
across supported devices and lighting conditions.

The exact thresholds must be set from pilot evidence, not invented as
universal values.

------------------------------------------------------------------------

# 29. Final Architecture Decisions

  Area                       Decision
  -------------------------- ---------------------------------------------------------
  Product                    Separate EgvoX Capture application
  Platforms                  Native Android and iOS only
  Android                    Kotlin + Jetpack Compose
  iOS                        Swift + SwiftUI
  Camera                     CameraX / AVFoundation
  On-device AI               LiteRT / Core ML / validated platform runtimes
  Shared public backend      Existing FastAPI
  High-performance backend   Rust internal services
  Database                   Existing EgvoX Supabase PostgreSQL
  Authentication             Existing Supabase Auth
  Storage                    Existing private Supabase Storage
  Queue                      Durable PostgreSQL queue or approved durable broker
  Model Router               Centralized policy-aware routing
  LLM/VLM                    Structured, evidence-grounded assistance
  Annotation                 Versioned multi-layer annotation engine
  QA                         Technical + visual + semantic + annotation + governance
  Voice guidance             Native TTS with priority and cooldown
  Orchestration              Durable workflow engine
  Memory                     Scoped, versioned production context
  Earnings                   Existing EgvoX financial domain
  Deployment                 Independent mobile releases and worker services

## 29.1 Critical architectural clarification

Rust is not a second business backend. FastAPI remains the public and
shared platform boundary. Rust is introduced for internal
performance-sensitive services. Both integrate with the same existing
database and domain contracts.

Similarly, LLMs do not replace deterministic QA, and on-device detection
does not replace server-side acceptance. Each layer has a distinct
responsibility.

## 29.2 Target product outcome

A contributor should be able to:

1.  Sign in with one EgvoX account.
2.  Select an authorized production task.
3.  Understand exactly what needs to be recorded.
4.  Mount a smartphone on a headstrap.
5.  Start recording.
6.  Receive live object, hand, and framing guidance.
7.  Hear a spoken warning when required visual evidence is missing.
8.  Finish recording and receive local quality feedback.
9.  Upload reliably, including after connectivity interruptions.
10. Follow AI annotation and automated QA.
11. Correct or resubmit when required.
12. Receive earnings for accepted production units through the existing
    EgvoX financial system.

For EgvoX, the goal is not simply to build another video recorder. It is
to build a **task-aware, AI-assisted data production system** in which
capture quality, annotation provenance, QA evidence, enterprise
requirements, and contributor earnings are connected end to end.

------------------------------------------------------------------------

# 30. Engineering Governance and Source-of-Truth Rules

Before implementation, engineering agents must follow this sequence:

``` text
READ
  -> UNDERSTAND
  -> INSPECT
  -> RECONCILE REPOSITORY AND DATABASE
  -> IDENTIFY EXISTING DOMAIN SERVICES
  -> PLAN
  -> IMPLEMENT
  -> MIGRATE
  -> TEST
  -> SECURITY REVIEW
  -> PERFORMANCE REVIEW
  -> REPORT
```

Mandatory rules: - Read the current EgvoX Master PRD, continuation
context, architecture, implementation phases, and agent instructions. -
Inspect the actual repository and current main branch before proposing
file changes. - Inspect live Supabase schema, migrations, RLS, storage,
and existing financial domain. - Do not assume proposed table names
already exist. - Do not create a second user system or database. - Do
not create mock production data or claim unimplemented features are
live. - Do not change existing Marketplace behavior without
compatibility tests. - Every migration must be reversible or have a
documented recovery plan. - Every AI model must have version, evaluation
evidence, and rollback path. - Every workflow state transition must be
tested. - Every earning mutation must be atomic and idempotent. - Update
the canonical Master Context and implementation report after each
completed phase. - Report changed files, migrations, tests, known
limitations, and the next verified step.

**End of EgvoX Capture Master System Architecture.**
