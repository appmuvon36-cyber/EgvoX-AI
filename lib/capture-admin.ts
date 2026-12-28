// Capture console rules without UI: form values to API documents, and refusals to readable text.
// The server validates everything again. Undecided owner values stay "unset" placeholders; no threshold is ever invented here.

export type Tr = (en: string, id: string) => string;
export type Localized = { en: string; id: string };
export type OwnerDecision = { owner_decision: string; status: 'unset' };
export type RequiredObject = { key: string; grace_ms: unknown; missing_threshold_ms: unknown; recovery_ms: unknown; min_confidence_permille: unknown };
export type ProfileDocument = {
  schema_version: '1.0'; artifact_type: 'capture_profile'; profile_version_id: string; profile_key: string; version: number;
  video: { min_width: number; min_height: number; orientation: string; fps: number; codec: string[]; container: string[]; min_duration_ms: number; max_duration_ms: number;
    audio: 'on' | 'off' | OwnerDecision };
  sensors: { imu: boolean }; mounting: string[];
  preflight: { min_free_storage_bytes?: number; min_battery_percent?: number; max_thermal_state?: string };
  detection: { enabled: boolean; model_version_id: string | null; evaluation_report_id: string | null; sample_hz: unknown; required_objects: RequiredObject[] };
  guidance: { voice_enabled: boolean; prompt_catalog_version_id: string | null; evaluation_report_id: string | null; prompts_in_audio_track: boolean;
    global_cooldown_ms: unknown; cooldowns_ms: Record<string, unknown> };
  upload: { network: string; chunk_bytes: number };
};
export type AdminProfile = { id: string; status: 'draft' | 'published'; sha256: string | null; key_id: string | null; profile: ProfileDocument; published_at: string | null };

export const GATE_ITEMS = ['purpose_recorded', 'contributor_consent_ready', 'bystander_rules_ready', 'prohibited_scenes_ready', 'audio_policy_decided', 'retention_ready',
  'training_permission_recorded', 'export_scope_recorded'] as const;
export type GateItem = (typeof GATE_ITEMS)[number];
export type StaffGateItem = 'training_permission_recorded' | 'export_scope_recorded';
export type Gate = Record<GateItem, boolean>;

export type TaskSource = { kind: 'work_order_binding'; work_order_id: string; binding_version: number } | { kind: 'official_work_package'; work_package_id: string };
export type TaskContent = { purpose: Localized; steps: Localized[]; required_objects: { key: string; label: Localized }[]; acceptance_criteria: Localized[] };
export type AdminTaskInput = { source: TaskSource; title: string; content: TaskContent; profile_version_id: string; slots_total: number; slots_per_contributor: number;
  window_start: string; window_end: string; allowed_countries: string[]; reservation_ttl_seconds: number; qa_policy_version_id?: string | null };
export type AdminTask = { id: string; state: 'draft' | 'released' | 'revoked' | 'closed'; rights_gate: Gate; rights_gate_passed_at: string | null; input: AdminTaskInput;
  slots_held: number; created_at: string; source_summary?: { code: string; title: string | null; organization_name: string | null } | null };

// ------------------------------------------------------------------------------------------------------------ profiles
const unset = (decision: string): OwnerDecision => ({ owner_decision: decision, status: 'unset' });

export type ProfileForm = { profile_key: string; version: string; min_width: string; min_height: string; orientation: string; fps: string; codec: string[]; container: string[];
  min_minutes: string; min_seconds: string; max_minutes: string; max_seconds: string; audio: '' | 'on' | 'off'; imu: boolean; mounting: string[];
  storage_gb: string; battery: string; thermal: string; objects: string[]; network: string };

export const emptyProfileForm = (): ProfileForm => ({ profile_key: '', version: '1', min_width: '', min_height: '', orientation: '', fps: '', codec: [], container: [],
  min_minutes: '', min_seconds: '', max_minutes: '', max_seconds: '', audio: '', imu: false, mounting: [], storage_gb: '', battery: '', thermal: '', objects: [], network: '' });

const minutesAndSeconds = (ms: number) => [String(Math.floor(ms / 60000)), String((ms % 60000) / 1000)];

export function profileToForm(d: ProfileDocument): ProfileForm {
  const [min_minutes, min_seconds] = minutesAndSeconds(d.video.min_duration_ms); const [max_minutes, max_seconds] = minutesAndSeconds(d.video.max_duration_ms);
  const { min_free_storage_bytes: storage, min_battery_percent: battery, max_thermal_state: thermal } = d.preflight;
  return { profile_key: d.profile_key, version: String(d.version), min_width: String(d.video.min_width), min_height: String(d.video.min_height), orientation: d.video.orientation,
    fps: String(d.video.fps), codec: d.video.codec, container: d.video.container, min_minutes, min_seconds, max_minutes, max_seconds,
    audio: typeof d.video.audio === 'string' ? d.video.audio : '', imu: d.sensors.imu, mounting: d.mounting,
    storage_gb: storage === undefined ? '' : String(storage / 1e9), battery: battery === undefined ? '' : String(battery), thermal: thermal || '',
    objects: d.detection.required_objects.map((o) => o.key), network: d.upload.network };
}

/** Whole milliseconds from a minutes field and a seconds field; an empty field counts as zero. */
export const toMilliseconds = (minutes: string, seconds: string) => Math.round((Number(minutes || 0) * 60 + Number(seconds || 0)) * 1000);

/** The document to send. Detection and voice guidance stay off in C3, so their values are always placeholders. */
export function buildProfile(f: ProfileForm, id: string): ProfileDocument {
  const threshold = () => unset('OD-C1');
  return {
    schema_version: '1.0', artifact_type: 'capture_profile', profile_version_id: id, profile_key: f.profile_key.trim(), version: Number(f.version),
    video: { min_width: Number(f.min_width), min_height: Number(f.min_height), orientation: f.orientation, fps: Number(f.fps), codec: f.codec, container: f.container,
      min_duration_ms: toMilliseconds(f.min_minutes, f.min_seconds), max_duration_ms: toMilliseconds(f.max_minutes, f.max_seconds), audio: f.audio || unset('OD-C6') },
    sensors: { imu: f.imu }, mounting: f.mounting,
    preflight: { ...(f.storage_gb ? { min_free_storage_bytes: Math.round(Number(f.storage_gb) * 1e9) } : {}), ...(f.battery ? { min_battery_percent: Number(f.battery) } : {}),
      ...(f.thermal ? { max_thermal_state: f.thermal } : {}) },
    detection: { enabled: false, model_version_id: null, evaluation_report_id: null, sample_hz: threshold(), required_objects: f.objects.map((key) => ({ key: key.trim(),
      grace_ms: threshold(), missing_threshold_ms: threshold(), recovery_ms: threshold(), min_confidence_permille: threshold() })) },
    guidance: { voice_enabled: false, prompt_catalog_version_id: null, evaluation_report_id: null, prompts_in_audio_track: false, global_cooldown_ms: threshold(), cooldowns_ms: {} },
    // Fixed by Supabase Storage (capture-profile.schema.json).
    upload: { network: f.network, chunk_bytes: 6291456 },
  };
}

export const audioLabel = (audio: ProfileDocument['video']['audio'], t: Tr) => (audio === 'on' ? t('On', 'Hidup') : audio === 'off' ? t('Off', 'Mati') : t('Not decided', 'Belum diputuskan'));
export function durationLabel(ms: number, t: Tr): string {
  const [m, s] = minutesAndSeconds(ms);
  return [m !== '0' ? `${m} ${t('min', 'mnt')}` : '', s !== '0' || m === '0' ? `${s} ${t('sec', 'dtk')}` : ''].filter(Boolean).join(' ');
}

// --------------------------------------------------------------------------------------------------------------- tasks
export type TaskForm = { kind: '' | TaskSource['kind']; source: TaskSource | null; sourceLabel: string; title: string; purpose: Localized; steps: Localized[]; criteria: Localized[];
  profileId: string; policyId: string; labels: Record<string, Localized>; slots: string; perContributor: string; start: string; end: string; countries: string[]; ttlHours: string; ttlMinutes: string };

const blank = (): Localized => ({ en: '', id: '' });
export const emptyTaskForm = (): TaskForm => ({ kind: '', source: null, sourceLabel: '', title: '', purpose: blank(), steps: [blank()], criteria: [blank()], profileId: '', policyId: '', labels: {},
  slots: '', perContributor: '', start: '', end: '', countries: [], ttlHours: '', ttlMinutes: '' });

/** A new draft from an existing task. The source and dates are chosen again: the binding or the window may have changed since. */
export function copyTask(input: AdminTaskInput): TaskForm {
  const { content } = input;
  return { ...emptyTaskForm(), kind: input.source.kind, title: input.title, purpose: { ...content.purpose }, steps: content.steps.map((x) => ({ ...x })),
    criteria: content.acceptance_criteria.map((x) => ({ ...x })), profileId: input.profile_version_id, policyId: input.qa_policy_version_id || '', labels: Object.fromEntries(content.required_objects.map((o) => [o.key, { ...o.label }])),
    slots: String(input.slots_total), perContributor: String(input.slots_per_contributor), countries: [...input.allowed_countries],
    ttlHours: String(Math.floor(input.reservation_ttl_seconds / 3600)), ttlMinutes: String((input.reservation_ttl_seconds % 3600) / 60) };
}

/** A datetime-local value, read in the browser's time zone, as UTC with milliseconds. */
export const toUtc = (local: string) => new Date(local).toISOString();
export const ttlSeconds = (f: Pick<TaskForm, 'ttlHours' | 'ttlMinutes'>) => Math.round(Number(f.ttlHours || 0) * 3600 + Number(f.ttlMinutes || 0) * 60);

const trimmed = (x: Localized): Localized => ({ en: x.en.trim(), id: x.id.trim() });

/** What still stops the draft from being saved, beyond the fields that the browser marks as required. */
export function taskProblems(f: TaskForm, objectKeys: string[], t: Tr): string[] {
  const texts = [f.purpose, ...f.steps, ...f.criteria, ...objectKeys.map((k) => f.labels[k] || blank())];
  return [
    f.source ? '' : t('Choose a source.', 'Pilih sumber.'),
    f.title.trim().length < 3 ? t('Write a title of at least 3 characters.', 'Tulis judul minimal 3 karakter.') : '',
    texts.some((x) => !x.en.trim() || !x.id.trim()) ? t('Fill in every text in both languages.', 'Isi setiap teks dalam kedua bahasa.') : '',
    f.start && f.end && new Date(f.end) <= new Date(f.start) ? t('The closing time must be after the opening time.', 'Waktu tutup harus setelah waktu buka.') : '',
    f.kind === 'official_work_package' && Number(f.perContributor) > Number(f.slots)
      ? t('Recordings per contributor cannot exceed the total.', 'Rekaman per kontributor tidak boleh melebihi jumlah rekaman.') : '',
    f.countries.length ? '' : t('Choose at least one country.', 'Pilih minimal satu negara.'),
    ttlSeconds(f) >= 1 ? '' : t('Set the reservation time limit.', 'Isi batas waktu reservasi.'),
  ].filter(Boolean);
}

export function buildTask(f: TaskForm, objectKeys: string[]): AdminTaskInput {
  if (!f.source) throw new Error('source is required');
  const slots = Number(f.slots);
  return { source: f.source, title: f.title.trim(), content: { purpose: trimmed(f.purpose), steps: f.steps.map(trimmed), acceptance_criteria: f.criteria.map(trimmed),
    required_objects: objectKeys.map((key) => ({ key, label: trimmed(f.labels[key] || blank()) })) }, profile_version_id: f.profileId, slots_total: slots,
    // A Work Order belongs to one contributor, so both numbers are the same.
    slots_per_contributor: f.source.kind === 'work_order_binding' ? slots : Number(f.perContributor), window_start: toUtc(f.start), window_end: toUtc(f.end),
    allowed_countries: f.countries, reservation_ttl_seconds: ttlSeconds(f), ...(f.policyId ? { qa_policy_version_id: f.policyId } : {}) };
}

/** Staff confirm two items. The other six keep the server's answer, so an unproven item is never sent as true. */
export const releaseGate = (task: AdminTask, staff: Record<StaffGateItem, boolean>): Gate => ({ ...task.rights_gate, ...staff });

// ---------------------------------------------------------------------------------------------------------- processing
export const JOB_STATUSES = ['dead_letter', 'retry', 'running', 'queued'] as const;
export type JobStatus = (typeof JOB_STATUSES)[number];
export type ProcessingJob = { id: string; job_type: string; status: string; attempt_count: number; max_attempts: number; available_at: string; last_error: string | null; recording_id: string | null };
const JOB_STATUS_LABELS: Record<string, [string, string]> = { dead_letter: ['Failed', 'Gagal'], retry: ['Waiting to retry', 'Menunggu dicoba lagi'], running: ['Running', 'Berjalan'], queued: ['Queued', 'Dalam antrean'],
  succeeded: ['Done', 'Selesai'], cancelled: ['Cancelled', 'Dibatalkan'] };
const JOB_TYPE_LABELS: Record<string, [string, string]> = { validate: ['Check file', 'Periksa file'], purge: ['Delete file', 'Hapus file'], capture_sidecar: ['Check recording data', 'Periksa data rekaman'] };
const named = (labels: Record<string, [string, string]>, key: string, t: Tr) => (labels[key] ? t(...labels[key]) : key.replaceAll('_', ' '));
export const jobStatusLabel = (status: string, t: Tr) => named(JOB_STATUS_LABELS, status, t);
export const jobTypeLabel = (type: string, t: Tr) => named(JOB_TYPE_LABELS, type, t);

// ------------------------------------------------------------------------------------------------------------- devices
export type AdminDevice = { id: string; platform: string; model: string; os_version: string; app_version: string; integrity: { status: string; checked_at: string | null };
  registered_at: string; last_seen_at: string | null; revoked_at: string | null; user_id: string; review_required: boolean; revoke_reason: string | null;
  /** Null: not on the phone list. Left out by a server without the list. */
  phone_model?: { brand: string; name: string } | null };
const INTEGRITY_LABELS: Record<string, [string, string]> = { not_checked: ['Not checked yet', 'Belum diperiksa'], passed: ['Passed', 'Lolos'], failed: ['Failed', 'Gagal'], unavailable: ['Could not be checked', 'Tidak dapat diperiksa'] };
export const integrityLabel = (status: string, t: Tr) => named(INTEGRITY_LABELS, status, t);

// ----------------------------------------------------------------------------------------- on-device models (MODEL_BUNDLE.md)
export const MODEL_FORMATS = ['tflite', 'task', 'mlmodel', 'mlpackage_aar'] as const;
export const MODEL_FILE_MAX_BYTES = 268_435_456;
export type ModelFile = { sha256: string; size_bytes: number; format: string; status: 'pending' | 'verified'; verified_at: string | null; created_at: string };
export type ManifestModel = { model_version_id: string; role: string; platform: string; runtime?: { name?: string }; files?: unknown[] };
export type ModelManifest = Record<string, unknown> & { bundle_version_id: string; bundle_key: string; version: number; models: ManifestModel[] };
export type Provenance = { source: string; license: string; rights_reference: string };
export type ModelBundle = { id: string; status: 'draft' | 'published'; revoked_at: string | null; sha256: string | null; key_id: string | null; manifest: ModelManifest; provenance: (Provenance & { model_version_id: string })[]; published_at: string | null };
export type ModelRevocation = { version_id: string; kind: 'bundle' | 'model'; reason: string; revoked_at: string };
export const emptyProvenance = (): Provenance => ({ source: '', license: '', rights_reference: '' });

/** The format that a file name suggests, or '' when staff must choose. */
export function modelFormat(name: string): string {
  const extension = name.toLowerCase().split('.').pop() || '';
  return extension === 'aar' ? 'mlpackage_aar' : (MODEL_FORMATS as readonly string[]).includes(extension) ? extension : '';
}
export const modelLabel = (m: Pick<ManifestModel, 'role' | 'platform'>, t: Tr) => `${m.role === 'hands' ? t('Hands', 'Tangan') : m.role === 'objects' ? t('Objects', 'Objek') : m.role} · ${m.platform === 'ios' ? 'iOS' : m.platform === 'android' ? 'Android' : m.platform}`;

/** Reads a pasted manifest far enough to list its models. The server checks the rest against the schema. */
export function parseManifest(text: string): ModelManifest | null {
  try {
    const value = JSON.parse(text);
    const models = value && typeof value === 'object' && !Array.isArray(value) ? value.models : null;
    if (!Array.isArray(models) || !models.length || !models.every((m) => m && typeof m === 'object' && typeof m.model_version_id === 'string')) return null;
    return new Set(models.map((m) => m.model_version_id)).size === models.length ? value : null;
  } catch { return null; }
}

/** Provenance rows to send. An untouched row is left out: the draft can be saved, and publishing then names it. */
export function buildProvenance(manifest: ModelManifest, rows: Record<string, Provenance>): { provenance: ModelBundle['provenance']; incomplete: boolean } {
  let incomplete = false; const provenance: ModelBundle['provenance'] = [];
  for (const { model_version_id } of manifest.models) {
    const row = rows[model_version_id] || emptyProvenance();
    const [source, license, rights_reference] = [row.source.trim(), row.license.trim(), row.rights_reference.trim()];
    if (source && license && rights_reference) provenance.push({ model_version_id, source, license, rights_reference });
    else if (source || license || rights_reference) incomplete = true;
  }
  return { provenance, incomplete };
}
/** A published bundle cannot change, so a correction starts as the next version under a new id. */
export const nextBundleVersion = (manifest: ModelManifest, id: string): ModelManifest => ({ ...manifest, bundle_version_id: id, version: manifest.version + 1 });

const MODEL_RULES: Record<string, [string, string]> = { version_revoked: ['this version is revoked', 'versi ini sudah dicabut'], provenance_missing: ['source, licence and rights reference are missing', 'sumber, lisensi, dan referensi hak belum diisi'],
  model_version_changed: ['differs from the same model in a published bundle; use a new model version ID', 'berbeda dari model yang sama di bundel terbit; gunakan ID versi model baru'],
  file_not_verified: ['the file is not uploaded and checked yet', 'file belum diunggah dan diperiksa'], file_mismatch: ['size or format differs from the uploaded file', 'ukuran atau format berbeda dari file yang diunggah'],
  metric_unknown: ['the server cannot measure this yet', 'server belum dapat mengukur ini'], reason_code_unknown: ['this reason is no longer active', 'alasan ini tidak lagi aktif'],
  draft_changed: ['the draft changed in the meantime; refresh and try again', 'draf berubah di tengah proses; muat ulang lalu coba lagi'] };
/** What stands in the way of a bundle. A schema rule without a text keeps its path and name, because staff wrote the document. */
export function modelIssueText(issues: unknown, t: Tr): string {
  if (!Array.isArray(issues)) return '';
  return issues.map((i: { path?: unknown; rule?: unknown }) => {
    const path = String(i?.path ?? ''); const rule = String(i?.rule ?? ''); const known = MODEL_RULES[rule]; if (!known) return `${path}: ${rule}`;
    const at = path.match(/^\/models\/(\d+)(?:\/files\/(\d+))?/); const gate = path.match(/^\/gates\/(\d+)/);
    const place = at ? `Model ${Number(at[1]) + 1}${at[2] ? `, file ${Number(at[2]) + 1}` : ''}` : gate ? `${t('Check', 'Pemeriksaan')} ${Number(gate[1]) + 1}` : t('Bundle', 'Bundel');
    return path === '/' ? t(...known) : `${place}: ${t(...known)}`;
  }).join('; ');
}

// ------------------------------------------------------------------------------------------ prompt catalogs (prompt-catalog.schema.json)
export type Prompt = { key: string; trigger: string; priority: string; cooldown_key: string; channels: { voice: boolean; visual: true; haptic: boolean }; text: Localized };
export type PromptCatalog = { schema_version: '1.0'; artifact_type: 'prompt_catalog'; catalog_version_id: string; version: number; prompts: Prompt[] };
export type AdminPromptCatalog = { id: string; status: 'draft' | 'published'; sha256: string | null; key_id: string | null; catalog: PromptCatalog; published_at: string | null };
export const PROMPT_TRIGGERS: Record<string, [string, string]> = { object_missing: ['Object not visible', 'Objek tidak terlihat'], hands_not_visible: ['Hands not visible', 'Tangan tidak terlihat'], framing_off: ['Camera aimed wrong', 'Arah kamera salah'],
  too_dark: ['Too dark', 'Terlalu gelap'], too_bright: ['Too bright', 'Terlalu terang'], camera_unstable: ['Camera unstable', 'Kamera goyang'], storage_low: ['Storage low', 'Penyimpanan hampir penuh'],
  thermal_warning: ['Phone too hot', 'Ponsel terlalu panas'], recording_stopped: ['Recording stopped', 'Rekaman berhenti'] };
export const PROMPT_PRIORITIES: Record<string, [string, string]> = { critical: ['Critical', 'Kritis'], high: ['High', 'Tinggi'], medium: ['Medium', 'Sedang'], low: ['Low', 'Rendah'] };
export const emptyPrompt = (): Prompt => ({ key: '', trigger: '', priority: '', cooldown_key: '', channels: { voice: false, visual: true, haptic: false }, text: { en: '', id: '' } });
/** Choosing the trigger fills the two keys that are still empty; staff can change them. */
export const withTrigger = (p: Prompt, trigger: string): Prompt => ({ ...p, trigger, key: p.key || trigger, cooldown_key: p.cooldown_key || trigger });
const PROMPT_KEY = /^[a-z][a-z0-9_]{1,59}$/;
const PROMPT_TEXT = /^[^\s{}<>]+(?: [^\s{}<>]+){0,5}$/;
const tidy = (text: string) => text.trim().replace(/\s+/g, ' ');
export const buildCatalog = (prompts: Prompt[], version: string, id: string): PromptCatalog => ({ schema_version: '1.0', artifact_type: 'prompt_catalog', catalog_version_id: id, version: Number(version),
  prompts: prompts.map((p) => ({ ...p, key: p.key.trim(), cooldown_key: p.cooldown_key.trim(), text: { en: tidy(p.text.en), id: tidy(p.text.id) } })) });
/** Checks before sending, in the order of the form. */
export function catalogProblems(catalog: PromptCatalog, t: Tr): string[] {
  const problems: string[] = [];
  catalog.prompts.forEach((p, n) => { const at = (en: string, id: string) => problems.push(t(`Text ${n + 1}: ${en}`, `Teks ${n + 1}: ${id}`));
    if (!PROMPT_KEY.test(p.key) || !PROMPT_KEY.test(p.cooldown_key)) at('keys use 2 to 60 lowercase letters, digits and underscores, starting with a letter.', 'kunci memakai 2 sampai 60 huruf kecil, angka, dan garis bawah, diawali huruf.');
    if ([p.text.en, p.text.id].some((x) => x.length > 80 || !PROMPT_TEXT.test(x))) at('write 1 to 6 words in each language, at most 80 characters, without { } < >.', 'tulis 1 sampai 6 kata per bahasa, paling banyak 80 karakter, tanpa { } < >.'); });
  if (new Set(catalog.prompts.map((p) => p.key)).size !== catalog.prompts.length) problems.push(t('Each text needs its own key.', 'Tiap teks perlu kunci sendiri.'));
  return problems;
}

// ------------------------------------------------------------------------------------------------- QA policies (qa-policy.schema.json)
export type GateCondition = { metric: string; operator: 'is_true' } | { metric: string; operator: 'gte' | 'lte'; threshold: number | OwnerDecision };
export type QaGate = { key: string; stage: string; severity: 'hard' | 'soft'; enabled: boolean; condition: GateCondition; on_fail: string; reason_codes: string[] };
export type QaPolicy = { schema_version: '1.0'; artifact_type: 'qa_policy'; policy_version_id: string; version: number; gates: QaGate[];
  routing: { inconclusive: 'REVIEW_REQUIRED'; independent_human_qa: true; evidence_deadline_minutes?: number | OwnerDecision; full_review_permille?: number | OwnerDecision } };
export type AdminQaPolicy = { id: string; status: 'draft' | 'published'; sha256: string | null; policy: QaPolicy; published_at: string | null };
/** The metrics that the server can measure (domains/capture/evaluation.py): number or yes/no, stage, texts. */
export const QA_METRICS: Record<string, { number: boolean; stage: string; label: [string, string] }> = {
  checksum_matches: { number: false, stage: 'technical', label: ['File arrived unchanged', 'File tiba tanpa perubahan'] }, content_unique: { number: false, stage: 'governance', label: ['Video was not used before', 'Video belum pernah dipakai'] },
  rights_gate_passed: { number: false, stage: 'governance', label: ['Task rights were confirmed', 'Hak task sudah dikonfirmasi'] }, device_active: { number: false, stage: 'governance', label: ['Phone is not revoked', 'Ponsel tidak dicabut'] },
  recorded_in_task_window: { number: false, stage: 'governance', label: ['Recorded while the task was open', 'Direkam saat task dibuka'] }, specification_checks_passed: { number: false, stage: 'technical', label: ['Matches the specification', 'Sesuai spesifikasi'] },
  analysis_succeeded: { number: false, stage: 'technical', label: ['Video analysis finished', 'Analisis video selesai'] }, frames_match_sidecar: { number: false, stage: 'technical', label: ['Frames match the recording data', 'Frame cocok dengan data rekaman'] },
  longest_frame_gap_ms: { number: true, stage: 'technical', label: ['Longest gap between frames (ms)', 'Jeda terpanjang antar-frame (ms)'] }, repeated_frames_permille: { number: true, stage: 'technical', label: ['Repeated frames (per 1,000)', 'Frame berulang (per 1.000)'] },
  dropped_frames: { number: true, stage: 'technical', label: ['Dropped frames', 'Frame hilang'] }, luma_median: { number: true, stage: 'visual', label: ['Median brightness', 'Kecerahan median'] }, sharpness_median: { number: true, stage: 'visual', label: ['Median sharpness', 'Ketajaman median'] } };
export const metricLabel = (metric: string, t: Tr) => (QA_METRICS[metric] ? t(...QA_METRICS[metric].label) : metric.replaceAll('_', ' '));
export const QA_CLASSES: Record<string, [string, string]> = { PROCESSING_FAILED: ['File problem (required check)', 'Masalah file (pemeriksaan wajib)'], POLICY_BLOCKED: ['Rule broken (required check)', 'Melanggar aturan (pemeriksaan wajib)'], REVIEW_REQUIRED: ['Needs a closer look', 'Perlu diperiksa teliti'],
  REVISION_REQUIRED: ['Suggest recording again', 'Sarankan rekam ulang'], REJECTED: ['Suggest rejection', 'Sarankan penolakan'], ACCEPTED: ['All checks passed', 'Semua pemeriksaan lolos'] };
export const STRICT_CLASSES = ['PROCESSING_FAILED', 'POLICY_BLOCKED'];

export type GateForm = { key: string; stage: string; metric: string; operator: '' | 'gte' | 'lte'; threshold: string; on_fail: string; reason_codes: string[]; enabled: boolean };
export type PolicyForm = { version: string; deadline: string; fullReview: string; gates: GateForm[] };
export const emptyGate = (): GateForm => ({ key: '', stage: '', metric: '', operator: '', threshold: '', on_fail: '', reason_codes: [], enabled: true });
export const emptyPolicy = (version: number): PolicyForm => ({ version: String(version), deadline: '', fullReview: '', gates: [emptyGate()] });
/** A new metric resets the comparison. The key follows the metric until staff write their own. */
export const withMetric = (g: GateForm, metric: string): GateForm => ({ ...g, metric, stage: QA_METRICS[metric]?.stage || g.stage, operator: '', threshold: '', key: !g.key || g.key === g.metric ? metric : g.key });
const numeric = (g: GateForm) => QA_METRICS[g.metric]?.number ?? Boolean(g.operator);
const numberText = (v: unknown, factor = 1) => (typeof v === 'number' ? String(v / factor) : '');

export const policyToForm = (p: QaPolicy): PolicyForm => ({ version: String(p.version), deadline: numberText(p.routing.evidence_deadline_minutes), fullReview: numberText(p.routing.full_review_permille, 10),
  gates: p.gates.map(({ condition: c, key, stage, on_fail, reason_codes, enabled }) => ({ key, stage, metric: c.metric, operator: c.operator === 'is_true' ? '' : c.operator, threshold: c.operator === 'is_true' ? '' : numberText(c.threshold), on_fail, reason_codes, enabled })) });

/** Empty values stay undecided: a limit becomes the OD-C1 placeholder, the deadline and the share are left out. */
export function buildPolicy(f: PolicyForm, id: string): QaPolicy {
  return { schema_version: '1.0', artifact_type: 'qa_policy', policy_version_id: id, version: Number(f.version),
    gates: f.gates.map((g) => ({ key: g.key.trim(), stage: g.stage, severity: STRICT_CLASSES.includes(g.on_fail) ? 'hard' : 'soft', enabled: g.enabled,
      condition: numeric(g) ? { metric: g.metric, operator: g.operator as 'gte' | 'lte', threshold: g.threshold ? Number(g.threshold) : unset('OD-C1') } : { metric: g.metric, operator: 'is_true' }, on_fail: g.on_fail, reason_codes: g.reason_codes })),
    routing: { inconclusive: 'REVIEW_REQUIRED', independent_human_qa: true, ...(f.deadline ? { evidence_deadline_minutes: Number(f.deadline) } : {}), ...(f.fullReview ? { full_review_permille: Math.round(Number(f.fullReview) * 10) } : {}) } };
}
export function policyProblems(f: PolicyForm, t: Tr): string[] {
  const problems: string[] = [];
  f.gates.forEach((g, n) => { const at = (en: string, id: string) => problems.push(t(`Check ${n + 1}: ${en}`, `Pemeriksaan ${n + 1}: ${id}`));
    if (!PROMPT_KEY.test(g.key.trim())) at('the key uses 2 to 60 lowercase letters, digits and underscores, starting with a letter.', 'kunci memakai 2 sampai 60 huruf kecil, angka, dan garis bawah, diawali huruf.');
    if (g.enabled && numeric(g) && !g.threshold) at('set the limit, or turn the check off until it is decided.', 'isi batasnya, atau matikan pemeriksaan ini sampai batasnya diputuskan.');
    if (!STRICT_CLASSES.includes(g.on_fail) && !g.reason_codes.length) at('choose at least one reason.', 'pilih minimal satu alasan.');
    if (g.reason_codes.length > 10) at('choose at most 10 reasons.', 'pilih paling banyak 10 alasan.'); });
  if (new Set(f.gates.map((g) => g.key.trim())).size !== f.gates.length) problems.push(t('Each check needs its own key.', 'Tiap pemeriksaan perlu kunci sendiri.'));
  if (!f.gates.some((g) => g.enabled && STRICT_CLASSES.includes(g.on_fail))) problems.push(t('At least one active check must be a required check.', 'Minimal satu pemeriksaan aktif harus berupa pemeriksaan wajib.'));
  return problems;
}

/** Automated evidence of one recording in a review. While it is hidden, the class and the checks are not sent. */
/** A null id: the checks were not finished when the recording was sent. */
export type CaptureEvaluation = { id: string | null; full_review: boolean; hidden: boolean; class?: string; reason_codes?: string[]; policy_version_id?: string | null; created_at?: string | null;
  gates?: { key: string; metric: string; operator: string; threshold: number | null; value: boolean | number | null; result: string; on_fail: string; reason_codes: string[] }[] };
export const strictFailure = (e?: CaptureEvaluation | null) => Boolean(e && !e.hidden && STRICT_CLASSES.includes(e.class || ''));

// ------------------------------------------------------------------------------------------------------------ phone list (FR-C-07)
export type PhoneModelInput = { platform: 'android' | 'ios'; brand: string; name: string; recommendation: 'recommended' | 'known'; camera_note: Localized | null; identifiers: string[]; source_url: string | null; test_report: string | null; status: 'draft' | 'active' | 'retired' };
export type AdminPhoneModel = PhoneModelInput & { id: string; updated_at: string };
export type PhoneForm = { platform: '' | 'android' | 'ios'; brand: string; name: string; recommendation: '' | 'recommended' | 'known'; camera_note: Localized; identifiers: string; source_url: string; test_report: string; status: PhoneModelInput['status'] };
export const phoneToForm = (m?: Partial<PhoneModelInput>): PhoneForm => ({ platform: m?.platform || '', brand: m?.brand || '', name: m?.name || '', recommendation: m?.recommendation || '', camera_note: m?.camera_note || { en: '', id: '' },
  identifiers: (m?.identifiers || []).join('\n'), source_url: m?.source_url || '', test_report: m?.test_report || '', status: m?.status || 'draft' });
/** One code per line. The server compares codes without case, so a repeated one is dropped. */
const phoneCodes = (text: string) => text.split('\n').map((x) => x.trim()).filter((x, n, all) => x && all.findIndex((y) => y.toLowerCase() === x.toLowerCase()) === n);
export function buildPhone(f: PhoneForm): PhoneModelInput {
  const note = { en: f.camera_note.en.trim(), id: f.camera_note.id.trim() };
  return { platform: f.platform as PhoneModelInput['platform'], brand: f.brand.trim(), name: f.name.trim(), recommendation: f.recommendation as PhoneModelInput['recommendation'], camera_note: note.en ? note : null,
    identifiers: phoneCodes(f.identifiers), source_url: f.source_url.trim() || null, test_report: f.test_report.trim() || null, status: f.status };
}
export function phoneProblems(f: PhoneForm, t: Tr): string[] {
  const codes = phoneCodes(f.identifiers); const problems: string[] = [];
  if (!f.brand.trim() || !f.name.trim()) problems.push(t('Fill in the brand and the phone name.', 'Isi merek dan nama ponsel.'));
  if (!codes.length || codes.length > 100) problems.push(t('Enter 1 to 100 model codes.', 'Isi 1 sampai 100 kode model.'));
  if (codes.some((x) => x.length < 3 || x.length > 120)) problems.push(t('A model code has 3 to 120 characters.', 'Kode model terdiri dari 3 sampai 120 karakter.'));
  if (!f.camera_note.en.trim() !== !f.camera_note.id.trim()) problems.push(t('Write the camera note in both languages, or leave both empty.', 'Tulis catatan kamera dalam dua bahasa, atau kosongkan keduanya.'));
  return problems;
}

// ------------------------------------------------------------------------------------------------------------ refusals
const PATH_LABELS: [string, string, string][] = [
  ['/profile_key', 'Profile key', 'Kunci profil'], ['/version', 'Version', 'Versi'], ['/video/min_width', 'Minimum width', 'Lebar minimum'], ['/video/min_height', 'Minimum height', 'Tinggi minimum'],
  ['/video/orientation', 'Orientation', 'Orientasi'], ['/video/fps', 'Frame rate (fps)', 'Frame rate (fps)'], ['/video/codec', 'Video codec', 'Codec video'],
  ['/video/container', 'File format', 'Format file'], ['/video/min_duration_ms', 'Shortest recording', 'Rekaman terpendek'], ['/video/max_duration_ms', 'Longest recording', 'Rekaman terpanjang'],
  ['/video/audio', 'Audio', 'Audio'], ['/mounting', 'Mounting', 'Pemasangan'], ['/preflight/min_free_storage_bytes', 'Free storage (GB)', 'Penyimpanan kosong (GB)'],
  ['/preflight/min_battery_percent', 'Battery (%)', 'Baterai (%)'], ['/preflight/max_thermal_state', 'Highest phone temperature', 'Suhu ponsel tertinggi'],
  ['/detection/required_objects', 'Required object keys', 'Kunci objek wajib'], ['/detection', 'Object detection', 'Deteksi objek'], ['/guidance', 'Voice guidance', 'Panduan suara'], ['/upload', 'Upload', 'Upload'],
  ['/routing/evidence_deadline_minutes', 'Waiting time for automated checks', 'Batas tunggu pemeriksaan otomatis'],
];
const RULE_LABELS: Record<string, [string, string]> = { duration_range: ['Shortest and longest recording', 'Rekaman terpendek dan terpanjang'], duplicate_object_key: ['Required object keys', 'Kunci objek wajib'] };
const SPEC_LABELS: Record<string, [string, string]> = { resolution: ['Resolution', 'Resolusi'], fps: ['Frame rate (fps)', 'Frame rate (fps)'], codec: ['Video codec', 'Codec video'],
  container: ['File format', 'Format file'], orientation: ['Orientation', 'Orientasi'], min_clip_duration_seconds: ['Shortest recording', 'Rekaman terpendek'],
  max_clip_duration_seconds: ['Longest recording', 'Rekaman terpanjang'], camera_mounting: ['Mounting', 'Pemasangan'], audio: ['Audio', 'Audio'], gps_location_policy: ['Location policy', 'Kebijakan lokasi'] };

function issueFields(issues: unknown, t: Tr): string {
  if (!Array.isArray(issues)) return '';
  const names = issues.map((i: { path?: unknown; rule?: unknown }) => {
    const label = PATH_LABELS.find(([path]) => typeof i?.path === 'string' && i.path.startsWith(path)) || (RULE_LABELS[String(i?.rule)] ? ['', ...RULE_LABELS[String(i.rule)]] : null);
    return label ? t(label[1], label[2]) : '';
  });
  return [...new Set(names.filter(Boolean))].join(', ');
}

type Refusal = { message: string; status?: number; code?: string; details?: Record<string, unknown> };
/** Text for a failed Capture console call. Anything not listed keeps the server's own (translated) message. */
export function captureErrorText(error: unknown, t: Tr, fallback: string): string {
  if (!(error instanceof Error)) return fallback;
  const { message, code, details = {} } = error as Refusal;
  const fields = issueFields(details.issues, t);
  switch (code) {
    case 'rights_gate_incomplete': return t('Some rights items are still missing.', 'Masih ada butir hak yang belum terpenuhi.');
    case 'profile_specification_mismatch': {
      const names = Array.isArray(details.fields) ? details.fields.map((k) => (SPEC_LABELS[String(k)] ? t(...SPEC_LABELS[String(k)]) : String(k))).join(', ') : '';
      return names ? t(`The profile does not match the specification: ${names}.`, `Profil tidak cocok dengan spesifikasi: ${names}.`)
        : t('The specification changed. Copy this task to a new draft.', 'Spesifikasi berubah. Salin task ini ke draf baru.');
    }
    case 'owner_decision_unset': return fields ? t(`Some values are not decided yet: ${fields}.`, `Ada nilai yang belum diputuskan: ${fields}.`) : message;
    case 'feature_not_available': return t('Detection and voice guidance cannot be enabled yet.', 'Deteksi dan panduan suara belum dapat diaktifkan.');
    case 'signing_unavailable': return t('Publishing is not available yet because the signing key is not set up.', 'Belum dapat diterbitkan karena kunci tanda tangan belum disiapkan.');
    case 'job_not_requeueable': return t('This job is no longer failed. Refresh the list.', 'Pekerjaan ini tidak lagi berstatus gagal. Muat ulang daftar.');
    case 'model_bundle_invalid': { const found = modelIssueText(details.issues, t); return found ? t(`Fix these points: ${found}.`, `Perbaiki hal ini: ${found}.`) : message; }
    case 'model_bundle_immutable': return t('A published bundle cannot be changed. Create a new version.', 'Bundel yang sudah terbit tidak dapat diubah. Buat versi baru.');
    case 'prompt_catalog_immutable': return t('Published texts cannot be changed. Create a new version.', 'Teks yang sudah terbit tidak dapat diubah. Buat versi baru.');
    case 'qa_policy_immutable': return t('Published rules cannot be changed. Create a new version.', 'Aturan yang sudah terbit tidak dapat diubah. Buat versi baru.');
    case 'qa_policy_invalid': case 'prompt_catalog_invalid': { const found = modelIssueText(details.issues, t); return found ? t(`Fix these points: ${found}.`, `Perbaiki hal ini: ${found}.`) : message; }
    case 'phone_model_taken': { const codes = Array.isArray(details.identifiers) ? details.identifiers.join(', ') : '';
      return codes ? t(`Another active phone already uses these model codes: ${codes}.`, `Ponsel aktif lain sudah memakai kode model ini: ${codes}.`) : message; }
    case 'model_file_conflict': return t('This file is already registered with another format.', 'File ini sudah terdaftar dengan format lain.');
    case 'upload_incomplete': return t('The file has not fully arrived, or it is being checked. Try again in a moment, or upload it again.', 'File belum terkirim utuh atau sedang diperiksa. Coba lagi sebentar lagi, atau unggah ulang.');
    case 'checksum_mismatch': return t('The uploaded file was damaged and has been removed. Upload it again.', 'File yang terkirim rusak dan sudah dihapus. Unggah lagi.');
    case 'profile_invalid': case 'VALIDATION_ERROR': return fields ? t(`Check these fields: ${fields}.`, `Periksa kolom ini: ${fields}.`) : message;
    default: return message || fallback;
  }
}
