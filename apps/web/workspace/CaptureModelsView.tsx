'use client';
// Capture C6 — registry of on-device models (FR-C-94, MODEL_BUNDLE.md): files, signed bundles, revocations. Publishing a bundle does not enable detection.
import React, { useCallback, useRef, useState } from 'react';
import { buildProvenance, emptyProvenance, MODEL_FILE_MAX_BYTES, MODEL_FORMATS, modelFormat, modelLabel, nextBundleVersion, parseManifest, type ModelBundle, type ModelFile, type ModelRevocation, type Provenance } from '@/lib/capture-admin';
import { EgvoxApiError } from '@/lib/egvox-api';
import { sha256File, tusUpload, type UploadContract } from '@/lib/media-upload';
import { ActionNotice, ConfirmDialog, Labelled, muted, PagedList, ReasonField, send, useCaptureAction, usePages, useT, when } from './capture-admin-ui';
import { card, input, primaryBtn, secondaryBtn } from './recruitment-ui';

const row = 'flex flex-wrap items-start justify-between gap-3 py-3';
const text = 'w-full min-w-0 sm:w-auto sm:flex-1 space-y-1 [overflow-wrap:anywhere]';
const megabytes = (bytes: number, locale: string) => `${(bytes / 1e6).toLocaleString(locale === 'id' ? 'id-ID' : 'en-US', { maximumFractionDigits: 2 })} MB`;
const PROVENANCE_LIMITS: Record<keyof Provenance, number> = { source: 500, license: 200, rights_reference: 500 };

const FilesSection: React.FC = () => {
  const { t, locale } = useT(); const pages = usePages<ModelFile>('/admin/capture/model-files'); const action = useCaptureAction();
  const [file, setFile] = useState<File | null>(null); const [format, setFormat] = useState(''); const [progress, setProgress] = useState(''); const picker = useRef<HTMLInputElement>(null);
  const tooLarge = Boolean(file && file.size > MODEL_FILE_MAX_BYTES); const empty = file?.size === 0;
  const complete = (sha256: string) => send<ModelFile>('POST', `/admin/capture/model-files/${sha256}/complete`);
  const upload = async () => { if (!file) return; pages.action.clear();
    const percent = (done: number) => `${Math.floor((done / file.size) * 100)}%`;
    const ok = await action.run(async () => {
      const sha256 = await sha256File(file, (done) => setProgress(`${t('Reading the file', 'Membaca file')} ${percent(done)}`));
      const { upload: contract } = await send<ModelFile & { upload: UploadContract | null }>('POST', '/admin/capture/model-files', { sha256, size_bytes: file.size, format });
      if (!contract) return; // already stored and checked
      try { await tusUpload(file, sha256, contract, (sent) => setProgress(`${t('Uploading', 'Mengunggah')} ${percent(sent)}`)); }
      catch (e) { throw new Error(e instanceof Error && e.message.includes('(413)') ? t('Storage does not accept a file this large.', 'Penyimpanan tidak menerima file sebesar ini.')
        : t('The upload was interrupted. Upload the same file again to continue.', 'Unggahan terputus. Unggah file yang sama lagi untuk melanjutkan.')); }
      setProgress(t('Checking the uploaded file', 'Memeriksa file yang diunggah')); await complete(sha256);
    }, t('The file is uploaded and checked.', 'File sudah diunggah dan diperiksa.'));
    setProgress(''); void pages.load(); if (ok) { setFile(null); setFormat(''); if (picker.current) picker.current.value = ''; } };
  const check = async (sha256: string) => { if (await pages.action.run(() => complete(sha256))) await pages.action.run(pages.load, t('The file is checked.', 'File sudah diperiksa.')); };
  return <section className={card + ' space-y-3'}><div><h2 className="font-bold">{t('Model files', 'File model')}</h2>
    <p className={muted}>{t('Upload each file first. The bundle manifest refers to it by its SHA-256.', 'Unggah tiap file lebih dulu. Manifest bundel merujuknya lewat SHA-256.')}</p></div>
    <form className="grid gap-3 sm:grid-cols-[1fr_12rem_auto] sm:items-end" onSubmit={(e) => { e.preventDefault(); void upload(); }}>
      <Labelled label={t('Model file', 'File model')}><input ref={picker} type="file" required disabled={action.busy} className={input} onChange={(e) => { const next = e.target.files?.[0] || null; action.clear(); setFile(next); setFormat(next ? modelFormat(next.name) : ''); }} /></Labelled>
      <Labelled label="Format"><select required className={input} disabled={action.busy} value={format} onChange={(e) => setFormat(e.target.value)}><option value="">{t('Choose', 'Pilih')}</option>{MODEL_FORMATS.map((f) => <option key={f}>{f}</option>)}</select></Labelled>
      <button className={primaryBtn} disabled={action.busy || !file || !format || tooLarge || empty}>{t('Upload file', 'Unggah file')}</button></form>
    {tooLarge || empty ? <p role="alert" className="text-xs text-[var(--egvox-danger)]">{empty ? t('The file is empty.', 'File kosong.') : t('A model file can be at most 256 MiB.', 'File model paling besar 256 MiB.')}</p> : null}
    {progress ? <p role="status" className="text-xs">{progress}</p> : null}<ActionNotice action={action} />
    <PagedList pages={pages} empty={t('No model files yet', 'Belum ada file model')} render={(f) => <li key={f.sha256} className={row}><div className={text}>
      <p className="font-semibold">{f.format} · {megabytes(f.size_bytes, locale)} · {f.status === 'verified' ? t('Checked', 'Sudah diperiksa') : t('Not complete', 'Belum lengkap')}</p>
      <p className={muted}>SHA-256 <span className="font-mono">{f.sha256}</span></p><p className={muted}>{t('Size in bytes', 'Ukuran dalam byte')} {f.size_bytes} · {when(f.created_at, locale)}</p></div>
      {f.status === 'pending' ? <button type="button" className={secondaryBtn} disabled={pages.action.busy} aria-label={t(`Check file ${f.sha256.slice(0, 8)}`, `Periksa file ${f.sha256.slice(0, 8)}`)} onClick={() => void check(f.sha256)}>{t('Check file', 'Periksa file')}</button> : null}</li>} /></section>;
};

type Draft = { id: string | null; manifest: string; rows: Record<string, Provenance> };
const toDraft = (b: ModelBundle, asNew: boolean): Draft => ({ id: asNew ? null : b.id, manifest: JSON.stringify(asNew ? nextBundleVersion(b.manifest, crypto.randomUUID()) : b.manifest, null, 2),
  rows: Object.fromEntries(b.provenance.map(({ model_version_id, ...p }) => [model_version_id, p])) });

const BundleEditor: React.FC<{ initial: Draft; onClose: () => void; onSaved: () => void }> = ({ initial, onClose, onSaved }) => {
  const { t } = useT(); const action = useCaptureAction(); const [draft, setDraft] = useState(initial); const [problem, setProblem] = useState('');
  const manifest = parseManifest(draft.manifest);
  const change = (patch: Partial<Draft>) => { setProblem(''); action.clear(); setDraft({ ...draft, ...patch }); };
  const labels: Record<keyof Provenance, string> = { source: t('Source', 'Sumber'), license: t('Licence', 'Lisensi'), rights_reference: t('Rights reference', 'Referensi hak') };
  const save = async () => {
    if (!manifest) return setProblem(t('The manifest must be valid JSON with a "models" list, and each model needs its own model_version_id.', 'Manifest harus berupa JSON yang valid dengan daftar "models", dan tiap model perlu model_version_id sendiri.'));
    const { provenance, incomplete } = buildProvenance(manifest, draft.rows);
    if (incomplete) return setProblem(t('For each model, fill in all three rights fields or leave all three empty.', 'Untuk tiap model, isi ketiga kolom hak atau kosongkan semuanya.'));
    // The schema refusal names the points to fix in the same way as a refused publication.
    if (await action.run(async () => { try { await send(draft.id ? 'PUT' : 'POST', '/admin/capture/model-bundles' + (draft.id ? `/${draft.id}` : ''), { manifest, provenance }); }
      catch (e) { throw e instanceof EgvoxApiError && e.code === 'VALIDATION_ERROR' && Array.isArray(e.details?.issues) ? Object.assign(new Error(e.message), { code: 'model_bundle_invalid', details: e.details }) : e; } })) onSaved(); };
  return <form className="space-y-3 rounded-xl border border-[var(--egvox-border-default)] p-4" onSubmit={(e) => { e.preventDefault(); void save(); }}>
    <h3 className="text-sm font-bold">{draft.id ? t('Edit bundle draft', 'Ubah draf bundel') : t('New bundle draft', 'Draf bundel baru')}</h3>
    <Labelled label={t('Bundle manifest (JSON)', 'Manifest bundel (JSON)')} hint={t('From the model evaluation. The format is described in MODEL_BUNDLE.md.', 'Dari evaluasi model. Formatnya dijelaskan di MODEL_BUNDLE.md.')}>
      <textarea required rows={12} spellCheck={false} className={input + ' font-mono text-xs'} value={draft.manifest} onChange={(e) => change({ manifest: e.target.value })} /></Labelled>
    {manifest?.models.map((m, n) => { const value = draft.rows[m.model_version_id] || emptyProvenance(); return <fieldset key={m.model_version_id} className="min-w-0"><legend className="text-xs font-bold [overflow-wrap:anywhere]">{t('Rights for model', 'Hak untuk model')} {n + 1} · {modelLabel(m, t)}</legend>
      <div className="mt-2 grid gap-3 sm:grid-cols-3">{(Object.keys(labels) as (keyof Provenance)[]).map((k) => <Labelled key={k} label={labels[k]}><input maxLength={PROVENANCE_LIMITS[k]} className={input} value={value[k]} onChange={(e) => change({ rows: { ...draft.rows, [m.model_version_id]: { ...value, [k]: e.target.value } } })} /></Labelled>)}</div></fieldset>; })}
    {problem ? <p role="alert" className="text-xs text-[var(--egvox-danger)]">{problem}</p> : null}<ActionNotice action={action} />
    <div className="flex flex-wrap gap-2"><button className={primaryBtn} disabled={action.busy}>{t('Save draft', 'Simpan draf')}</button><button type="button" className={secondaryBtn} disabled={action.busy} onClick={onClose}>{t('Cancel', 'Batal')}</button></div></form>;
};

type Confirm = { kind: 'publish'; bundle: ModelBundle } | { kind: 'revoke'; id: string; what: 'bundle' | 'model'; name: string };

export const CaptureModelsView: React.FC = () => {
  const { t, locale } = useT(); const bundles = usePages<ModelBundle>('/admin/capture/model-bundles'); const revocations = usePages<ModelRevocation>('/admin/capture/model-revocations');
  const dialog = useCaptureAction(); const { clear } = dialog; const [draft, setDraft] = useState<Draft | null>(null); const [confirm, setConfirm] = useState<Confirm | null>(null); const [reason, setReason] = useState('');
  const close = useCallback(() => { setConfirm(null); setReason(''); clear(); }, [clear]);
  const refreshed = async (message: string) => { void revocations.load(); await bundles.action.run(bundles.load, message); };
  const apply = async () => { if (!confirm) return;
    if (!await dialog.run(() => (confirm.kind === 'publish' ? send('POST', `/admin/capture/model-bundles/${confirm.bundle.id}/publish`) : send('POST', '/admin/capture/model-revocations', { version_id: confirm.id, reason: reason.trim() })))) return;
    const message = confirm.kind === 'publish' ? t('Bundle published.', 'Bundel diterbitkan.') : t('Version revoked.', 'Versi dicabut.'); close(); await refreshed(message); };
  const revoked = new Set(revocations.items?.map((r) => r.version_id)); const publishing = confirm?.kind === 'publish';
  return <div className="space-y-4"><p className="text-sm text-[var(--egvox-text-muted)]">{t('Models that the app may use on the phone. Object detection stays off until its thresholds are decided; publishing a bundle does not turn it on.', 'Model yang boleh dipakai aplikasi di ponsel. Deteksi objek tetap mati sampai ambangnya diputuskan; menerbitkan bundel tidak menyalakannya.')}</p>
    <FilesSection />
    <section className={card + ' space-y-3'}><div className="flex flex-wrap items-center justify-between gap-3"><h2 className="font-bold">{t('Model bundles', 'Bundel model')}</h2>
      {draft ? null : <button type="button" className={primaryBtn} onClick={() => setDraft({ id: null, manifest: '', rows: {} })}>{t('Create bundle draft', 'Buat draf bundel')}</button>}</div>
      {draft ? <BundleEditor key={draft.id || draft.manifest} initial={draft} onClose={() => setDraft(null)} onSaved={() => { setDraft(null); void refreshed(t('Draft saved.', 'Draf disimpan.')); }} /> : null}
      <PagedList pages={bundles} empty={t('No model bundles yet', 'Belum ada bundel model')} render={(b) => { const name = `${b.manifest.bundle_key} v${b.manifest.version}`; const live = b.status === 'published' && !b.revoked_at;
        return <li key={b.id} className="space-y-3 py-3"><div className="flex flex-wrap items-start justify-between gap-3"><div className={text}><p className="font-semibold">{name} · {b.revoked_at ? t('Revoked', 'Dicabut') : b.status === 'published' ? t('Published', 'Terbit') : t('Draft', 'Draf')}</p>
          <p className={muted}>ID {b.id}{b.published_at ? ` · ${when(b.published_at, locale)}` : ''}</p></div>
          <div className="flex flex-wrap gap-2">{b.status === 'draft' ? <><button type="button" className={secondaryBtn} disabled={Boolean(draft)} aria-label={t(`Edit ${name}`, `Ubah ${name}`)} onClick={() => setDraft(toDraft(b, false))}>{t('Edit', 'Ubah')}</button>
            <button type="button" className={primaryBtn} aria-label={t(`Publish ${name}`, `Terbitkan ${name}`)} onClick={() => setConfirm({ kind: 'publish', bundle: b })}>{t('Publish', 'Terbitkan')}</button></>
            : <button type="button" className={secondaryBtn} disabled={Boolean(draft)} aria-label={t(`New version of ${name}`, `Versi baru dari ${name}`)} onClick={() => setDraft(toDraft(b, true))}>{t('New version', 'Versi baru')}</button>}
            {live ? <button type="button" className={secondaryBtn} aria-label={t(`Revoke bundle ${name}`, `Cabut bundel ${name}`)} onClick={() => setConfirm({ kind: 'revoke', id: b.id, what: 'bundle', name })}>{t('Revoke bundle', 'Cabut bundel')}</button> : null}</div></div>
          <ul className="space-y-2 border-l-2 border-[var(--egvox-border-default)] pl-3">{b.manifest.models.map((m) => { const rights = b.provenance.find((p) => p.model_version_id === m.model_version_id); const label = modelLabel(m, t);
            return <li key={m.model_version_id} className="flex flex-wrap items-start justify-between gap-2"><div className={text}><p className="text-xs font-semibold">{label} · {m.runtime?.name}{revoked.has(m.model_version_id) ? ` · ${t('Revoked', 'Dicabut')}` : ''}</p>
              <p className={muted}>ID {m.model_version_id}</p><p className={muted}>{rights ? `${rights.source} · ${rights.license} · ${rights.rights_reference}` : t('Rights not recorded yet', 'Hak belum dicatat')}</p></div>
              {live && !revoked.has(m.model_version_id) ? <button type="button" className={secondaryBtn} aria-label={t(`Revoke model ${label} in ${name}`, `Cabut model ${label} di ${name}`)} onClick={() => setConfirm({ kind: 'revoke', id: m.model_version_id, what: 'model', name: `${label}, ${name}` })}>{t('Revoke model', 'Cabut model')}</button> : null}</li>; })}</ul></li>; }} /></section>
    <section className={card + ' space-y-3'}><h2 className="font-bold">{t('Revoked versions', 'Versi yang dicabut')}</h2>
      <PagedList pages={revocations} empty={t('Nothing has been revoked', 'Belum ada yang dicabut')} render={(r) => <li key={r.version_id} className={row}><div className={text}><p className="font-semibold">{r.kind === 'bundle' ? t('Bundle', 'Bundel') : 'Model'} {r.version_id}</p>
        <p className={muted}>{when(r.revoked_at, locale)}: {r.reason}</p></div></li>} /></section>
    <ConfirmDialog open={Boolean(confirm)} danger={!publishing} action={dialog} busy={dialog.busy} disabled={!publishing && reason.trim().length < 3} onClose={close} onConfirm={() => void apply()}
      title={publishing ? t('Publish bundle', 'Terbitkan bundel') : confirm?.kind === 'revoke' && confirm.what === 'model' ? t('Revoke model', 'Cabut model') : t('Revoke bundle', 'Cabut bundel')} confirmLabel={publishing ? t('Publish', 'Terbitkan') : t('Revoke', 'Cabut')}>
      {confirm?.kind === 'publish' ? <p>{t(`Publish ${confirm.bundle.manifest.bundle_key} v${confirm.bundle.manifest.version}? It is signed and can no longer be changed.`, `Terbitkan ${confirm.bundle.manifest.bundle_key} v${confirm.bundle.manifest.version}? Bundel ditandatangani dan tidak dapat diubah lagi.`)}</p>
        : <><p>{confirm?.kind === 'revoke' ? confirm.what === 'model' ? t(`Revoke ${confirm.name}? The app stops using this model in every bundle that contains it. A recording in progress finishes. This cannot be undone.`, `Cabut ${confirm.name}? Aplikasi berhenti memakai model ini di semua bundel yang memuatnya. Rekaman yang sedang berjalan tetap selesai. Tindakan ini tidak dapat dibatalkan.`)
          : t(`Revoke ${confirm.name}? The app stops using this bundle. A recording in progress finishes. This cannot be undone.`, `Cabut ${confirm.name}? Aplikasi berhenti memakai bundel ini. Rekaman yang sedang berjalan tetap selesai. Tindakan ini tidak dapat dibatalkan.`) : null}</p><ReasonField min={3} value={reason} onChange={setReason} /></>}</ConfirmDialog></div>;
};
