// Run: node --test lib/capture-admin.test.mjs
process.env.TZ = 'Asia/Jakarta';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

const { buildCatalog, buildPhone, buildPolicy, buildProfile, buildProvenance, buildTask, captureErrorText, catalogProblems, copyTask, emptyGate, emptyPolicy, emptyProfileForm, emptyPrompt, emptyTaskForm, GATE_ITEMS, profileToForm, releaseGate, jobStatusLabel, jobTypeLabel, modelFormat, nextBundleVersion, parseManifest, phoneProblems, phoneToForm, policyProblems, policyToForm, strictFailure, taskProblems, toMilliseconds, withMetric, withTrigger } = await import('./capture-admin.ts');

const en = (a) => a;
const id = (_, b) => b;
const PROFILE_ID = '5b0f7f0e-3c0b-4d58-9c2a-6d3a1d1f0001';
const EXAMPLE_MANIFEST = JSON.parse(readFileSync(new URL('../packages/json-schemas/capture/examples/model-bundle-manifest.json', import.meta.url), 'utf8'));
const WORK_ORDER = { kind: 'work_order_binding', work_order_id: '5b0f7f0e-3c0b-4d58-9c2a-6d3a1d1f0002', binding_version: 3 };
const PACKAGE = { kind: 'official_work_package', work_package_id: '5b0f7f0e-3c0b-4d58-9c2a-6d3a1d1f0003' };

const profileForm = (patch = {}) => ({ ...emptyProfileForm(), profile_key: 'kitchen-head', min_width: '1920', min_height: '1080', orientation: 'landscape', fps: '30', codec: ['hevc'], container: ['mp4'],
  min_minutes: '1', min_seconds: '30.5', max_minutes: '10', audio: 'off', mounting: ['head'], objects: ['cutting_board'], network: 'wifi_only', ...patch });
const taskForm = (patch = {}) => ({ ...emptyTaskForm(), kind: 'work_order_binding', source: WORK_ORDER, title: ' Cook rice ', purpose: { en: 'Why ', id: 'Untuk apa' }, steps: [{ en: 'Wash', id: 'Cuci' }],
  criteria: [{ en: 'Hands visible', id: 'Tangan terlihat' }], profileId: PROFILE_ID, labels: { cutting_board: { en: 'Board', id: 'Talenan' } }, slots: '5', perContributor: '', start: '2026-12-29T08:00',
  end: '2026-12-30T08:00', countries: ['ID'], ttlHours: '1', ttlMinutes: '30', ...patch });
const refusal = (code, details = {}, message = 'server text') => Object.assign(new Error(message), { status: 409, code, details });

test('undecided owner values stay placeholders, never numbers', () => {
  const doc = buildProfile(profileForm({ audio: '' }), PROFILE_ID);
  const odC1 = { owner_decision: 'OD-C1', status: 'unset' };
  assert.deepEqual(doc.video.audio, { owner_decision: 'OD-C6', status: 'unset' });
  assert.deepEqual(doc.detection.sample_hz, odC1);
  const { key, ...thresholds } = doc.detection.required_objects[0];
  assert.equal(key, 'cutting_board');
  for (const value of Object.values(thresholds)) assert.deepEqual(value, odC1);
  assert.equal(doc.detection.enabled, false);
  assert.equal(doc.guidance.voice_enabled, false);
});

test('empty phone limits are left out, and a new form suggests no values', () => {
  assert.deepEqual(buildProfile(profileForm(), PROFILE_ID).preflight, {});
  assert.deepEqual(buildProfile(profileForm({ storage_gb: '2.5', battery: '20', thermal: 'fair' }), PROFILE_ID).preflight, { min_free_storage_bytes: 2_500_000_000, min_battery_percent: 20, max_thermal_state: 'fair' });
  const { min_width, fps, audio, network, max_minutes } = emptyProfileForm();
  assert.deepEqual([min_width, fps, audio, network, max_minutes], ['', '', '', '', '']);
});

test('a saved profile survives the round trip through the form', () => {
  assert.equal(toMilliseconds('1', '30.5'), 90500);
  const doc = buildProfile(profileForm({ storage_gb: '1.25', audio: '' }), PROFILE_ID);
  assert.deepEqual(buildProfile(profileToForm(doc), PROFILE_ID), doc);
});

test('a Work Order task belongs to one contributor; an official package keeps its own limit', () => {
  const work = buildTask(taskForm(), ['cutting_board']);
  assert.equal(work.slots_per_contributor, 5);
  assert.equal(work.title, 'Cook rice');
  assert.deepEqual(work.content.purpose, { en: 'Why', id: 'Untuk apa' });
  assert.equal(work.reservation_ttl_seconds, 5400);
  assert.equal(work.window_start, '2026-12-29T01:00:00.000Z');
  assert.equal(buildTask(taskForm({ kind: 'official_work_package', source: PACKAGE, perContributor: '2' }), []).slots_per_contributor, 2);
});

test('labels of objects that the chosen profile does not have are not sent', () => {
  assert.deepEqual(buildTask(taskForm(), []).content.required_objects, []);
});

test('a complete draft has no problems and each gap is named', () => {
  assert.deepEqual(taskProblems(taskForm(), ['cutting_board'], en), []);
  assert.equal(taskProblems(emptyTaskForm(), [], en).length, 5);
  assert.deepEqual(taskProblems(taskForm({ end: '2026-12-29T08:00' }), [], id), ['Waktu tutup harus setelah waktu buka.']);
  assert.deepEqual(taskProblems(taskForm(), ['knife'], en), ['Fill in every text in both languages.']);
  assert.deepEqual(taskProblems(taskForm({ kind: 'official_work_package', source: PACKAGE, perContributor: '6' }), [], en), ['Recordings per contributor cannot exceed the total.']);
});

test('a copied task asks for the source and dates again', () => {
  const copy = copyTask(buildTask(taskForm(), ['cutting_board']));
  assert.equal(copy.source, null);
  assert.deepEqual([copy.start, copy.end, copy.ttlHours, copy.ttlMinutes], ['', '', '1', '30']);
  assert.deepEqual(copy.labels, { cutting_board: { en: 'Board', id: 'Talenan' } });
});

test('staff can only confirm their own two items; server evidence is never overridden', () => {
  const rights_gate = Object.fromEntries(GATE_ITEMS.map((k) => [k, false]));
  const gate = releaseGate({ rights_gate }, { training_permission_recorded: true, export_scope_recorded: true });
  assert.deepEqual(Object.entries(gate).filter(([, v]) => v).map(([k]) => k), ['training_permission_recorded', 'export_scope_recorded']);
});

test('jobs have readable names, and an unknown one keeps its own', () => {
  assert.equal(jobStatusLabel('dead_letter', id), 'Gagal');
  assert.equal(jobTypeLabel('capture_sidecar', en), 'Check recording data');
  assert.equal(jobTypeLabel('new_check', en), 'new check');
});

test('refusals name the fields to fix', () => {
  assert.equal(captureErrorText(refusal('profile_specification_mismatch', { fields: ['fps', 'audio'] }), id, ''), 'Profil tidak cocok dengan spesifikasi: Frame rate (fps), Audio.');
  assert.equal(captureErrorText(refusal('profile_specification_mismatch'), en, ''), 'The specification changed. Copy this task to a new draft.');
  assert.equal(captureErrorText(refusal('owner_decision_unset', { issues: [{ path: '/video/audio' }] }), en, ''), 'Some values are not decided yet: Audio.');
  assert.equal(captureErrorText(refusal('something_else'), en, ''), 'server text');
  assert.equal(captureErrorText('not an error', en, 'fallback'), 'fallback');
});

test('a manifest is read only as far as its models', () => {
  assert.equal(parseManifest('not json'), null);
  assert.equal(parseManifest('{"models":[]}'), null);
  assert.equal(parseManifest('{"models":[{"role":"objects"}]}'), null);
  assert.equal(parseManifest('{"models":[{"model_version_id":"a"},{"model_version_id":"a"}]}'), null);
  assert.equal(parseManifest(JSON.stringify(EXAMPLE_MANIFEST)).models.length, EXAMPLE_MANIFEST.models.length);
});

test('rights rows are complete, absent, or named as incomplete', () => {
  const [first, second] = EXAMPLE_MANIFEST.models.map((m) => m.model_version_id);
  const full = { source: ' in-house ', license: 'internal', rights_reference: 'LEGAL-1' };
  assert.deepEqual(buildProvenance(EXAMPLE_MANIFEST, { [first]: full, other: full }), { provenance: [{ model_version_id: first, ...full, source: 'in-house' }], incomplete: false });
  assert.equal(buildProvenance(EXAMPLE_MANIFEST, { [second]: { ...full, license: ' ' } }).incomplete, true);
});

test('a new bundle version keeps the models and changes only its id and number', () => {
  assert.deepEqual(nextBundleVersion(EXAMPLE_MANIFEST, 'new'), { ...EXAMPLE_MANIFEST, bundle_version_id: 'new', version: EXAMPLE_MANIFEST.version + 1 });
});

test('bundle refusals say where the problem is, and unknown rules keep their path', () => {
  const issues = [{ path: '/models/0/files/1', rule: 'file_not_verified' }, { path: '/bundle_version_id', rule: 'version_revoked' }, { path: '/models/1/decoder', rule: 'pattern' }];
  assert.equal(captureErrorText(refusal('model_bundle_invalid', { issues }), id, ''), 'Perbaiki hal ini: Model 1, file 2: file belum diunggah dan diperiksa; Bundel: versi ini sudah dicabut; /models/1/decoder: pattern.');
  assert.deepEqual(['a.TFLITE', 'b.mlpackage.aar', 'c.zip'].map(modelFormat), ['tflite', 'mlpackage_aar', '']);
});

test('the shared example catalog survives the form unchanged', () => {
  const example = JSON.parse(readFileSync(new URL('../packages/json-schemas/capture/examples/prompt-catalog.json', import.meta.url), 'utf8'));
  assert.deepEqual(buildCatalog(example.prompts, String(example.version), example.catalog_version_id), example);
  assert.deepEqual(catalogProblems(example, en), []);
});

test('guidance texts are short, bilingual and have their own key', () => {
  const prompt = (patch) => ({ ...withTrigger(emptyPrompt(), 'too_dark'), priority: 'medium', text: { en: ' Too  dark. ', id: 'Terlalu gelap.' }, ...patch });
  const problems = (...prompts) => catalogProblems(buildCatalog(prompts, '1', PROFILE_ID), en);
  assert.deepEqual([prompt().key, prompt().cooldown_key, withTrigger(prompt({ key: 'mine' }), 'too_bright').key], ['too_dark', 'too_dark', 'mine']);
  assert.deepEqual(problems(prompt()), []);
  assert.equal(problems(prompt({ text: { en: 'one two three four five six seven', id: 'Satu' } })).length, 1);
  assert.equal(problems(prompt({ text: { en: 'Show {object}', id: 'Satu' } })).length, 1);
  assert.equal(problems(prompt({ text: { en: 'Too dark', id: '' } })).length, 1);
  assert.equal(problems(prompt({ key: 'Too-Dark' })).length, 1);
  assert.deepEqual(problems(prompt(), prompt()), ['Each text needs its own key.']);
});

test('the shared example policy survives the form, with its limit still undecided', () => {
  const example = JSON.parse(readFileSync(new URL('../packages/json-schemas/capture/examples/qa-policy.json', import.meta.url), 'utf8'));
  assert.deepEqual(buildPolicy(policyToForm(example), example.policy_version_id), example);
  assert.deepEqual(policyProblems(policyToForm(example), en), []);
});

test('policy limits are never invented and strict checks are required', () => {
  const strict = { ...withMetric(emptyGate(), 'checksum_matches'), on_fail: 'PROCESSING_FAILED' };
  const gap = { ...withMetric(emptyGate(), 'longest_frame_gap_ms'), operator: 'lte', on_fail: 'REVIEW_REQUIRED', reason_codes: ['file_corrupt'] };
  const form = (...gates) => ({ ...emptyPolicy(1), gates });
  assert.deepEqual(policyProblems(form(strict, gap), en), ['Check 2: set the limit, or turn the check off until it is decided.']);
  assert.deepEqual(policyProblems(form(strict, { ...gap, enabled: false }), en), []);
  assert.deepEqual(policyProblems(form({ ...gap, threshold: '5' }), en), ['At least one active check must be a required check.']);
  // Zero is a real limit, not an empty one.
  assert.deepEqual(policyProblems(form({ ...gap, threshold: '0' }), en), ['At least one active check must be a required check.']);
  assert.equal(buildPolicy(form({ ...gap, threshold: '0' }), 'x').gates[0].condition.threshold, 0);
  assert.deepEqual(policyProblems(form(strict, strict), en), ['Each check needs its own key.']);
  const built = buildPolicy({ ...form(strict, { ...gap, enabled: false }), fullReview: '12.5' }, PROFILE_ID);
  assert.deepEqual(built.gates.map((g) => g.severity), ['hard', 'soft']);
  assert.deepEqual(built.gates[1].condition.threshold, { owner_decision: 'OD-C1', status: 'unset' });
  assert.deepEqual(built.routing, { inconclusive: 'REVIEW_REQUIRED', independent_human_qa: true, full_review_permille: 125 });
  assert.equal(withMetric({ ...gap, key: 'mine' }, 'dropped_frames').key, 'mine');
});

test('a task names a policy only when one is chosen, and a copy keeps it', () => {
  assert.equal('qa_policy_version_id' in buildTask(taskForm(), ['cutting_board']), false);
  const task = buildTask(taskForm({ policyId: PROFILE_ID }), ['cutting_board']);
  assert.equal(task.qa_policy_version_id, PROFILE_ID);
  assert.equal(copyTask(task).policyId, PROFILE_ID);
});

test('policy refusals name the check, and only a visible strict failure needs a tolerance', () => {
  assert.equal(captureErrorText(refusal('qa_policy_invalid', { issues: [{ path: '/gates/1/condition', rule: 'metric_unknown' }] }), id, ''), 'Perbaiki hal ini: Pemeriksaan 2: server belum dapat mengukur ini.');
  assert.equal(captureErrorText(refusal('owner_decision_unset', { issues: [{ path: '/routing/evidence_deadline_minutes' }] }), en, ''), 'Some values are not decided yet: Waiting time for automated checks.');
  assert.deepEqual([null, { hidden: true }, { hidden: false, class: 'REJECTED' }, { hidden: false, class: 'POLICY_BLOCKED' }].map(strictFailure), [false, false, false, true]);
});

test('a phone keeps one code per variant and says nothing that staff did not enter', () => {
  const form = { ...phoneToForm({ platform: 'ios', identifiers: ['iPhone16,1'] }), brand: ' Apple ', name: 'iPhone', recommendation: 'known', identifiers: 'iPhone16,1\n\n IPHONE16,1 \niPhone16,2' };
  const built = buildPhone(form);
  assert.deepEqual(built, { platform: 'ios', brand: 'Apple', name: 'iPhone', recommendation: 'known', camera_note: null, identifiers: ['iPhone16,1', 'iPhone16,2'], source_url: null, test_report: null, status: 'draft' });
  assert.deepEqual(buildPhone(phoneToForm(built)), built);
  assert.deepEqual(phoneProblems(form, en), []);
  assert.equal(phoneProblems({ ...form, brand: ' ', identifiers: 'xy', camera_note: { en: 'Wide lens', id: '' } }, en).length, 3);
  const taken = Object.assign(new Error('x'), { code: 'phone_model_taken', details: { identifiers: ['iPhone16,1'] } });
  assert.equal(captureErrorText(taken, en, ''), 'Another active phone already uses these model codes: iPhone16,1.');
});
