'use client';
// Phase 13 — Dataset Packaging & Delivery (Master PRD §10.1–10.3, Phase 13). Every value comes from FastAPI: contributor
// rights and consent declarations, independent platform rights review, versioned dataset packages built from QA-accepted
// media with verified rights, immutable manifests, time-boxed download grants and package acceptance. No fixture data.
import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { egvoxApi } from '@/lib/egvox-api';
import { EnterpriseDeliverySubmit } from './ProductionViews';
import { useAppState } from '@/lib/hooks/useAppState';
import { activeVendorOrg } from './RecruitmentViews';
import { card, idempotencyKey, input, LoadingBlock, Notice, primaryBtn, secondaryBtn, StatusPill } from './recruitment-ui';

type License = { license: string; territory: string; duration: string; permitted_use: string; ai_training?: string };
type RightsMedia = { media_version_id: string; version: number; media_status: string; title: string; work_order_code: string; duration_ms: number | null;
  declaration_id: string | null; declaration_status: string | null; review_notes: string | null };
type Candidate = { media_version_id: string; title: string; version: number; work_order_code: string; rights_status: string | null; packageable: boolean;
  annotation_tasks: number; size_bytes: number; license_terms: License | null };
type PackageRow = { id: string; project_title: string; version: number; title: string; status: string; file_count: number; total_bytes: number; acceptance: string | null; created_at: string };
type PackageFile = { id: string; media_version_id: string; file_name: string; sha256: string; size_bytes: number; duration_ms: number | null; work_order_code: string;
  annotation_task_count: number; rights_status: string };
type Grant = { id: string; grantee_user_id: string; grantee_name: string | null; expires_at: string; max_downloads: number; downloads_used: number; status: string };
type PackageDetail = { id: string; project_id: string; project_title: string; organization_id: string; version: number; title: string; description: string; status: string;
  license_terms: License; manifest_sha256: string | null; file_count: number; total_bytes: number; files: PackageFile[]; manifests: { kind: string; sha256: string }[];
  acceptance: { decision: string; criteria_results: { criterion: string; met: boolean; note?: string }[]; notes: string; created_at: string } | null; grants: Grant[];
  can_manage: boolean; can_accept: boolean; my_grant_id: string | null; rights_blocked: number; criteria: string[] };

const errorText = (e: unknown, fallback: string) => (e instanceof Error ? e.message : fallback);
const post = <T,>(path: string, body: unknown, idem = false) => egvoxApi<T>(path, { method: 'POST', body: JSON.stringify(body), headers: idem ? { 'Idempotency-Key': idempotencyKey() } : undefined });
const mb = (b: number) => (b / 1048576).toFixed(1) + ' MB';
const useT = () => { const { locale } = useAppState(); const id = locale === 'id'; const t = useMemo(() => (en: string, idn: string) => (id ? idn : en), [id]); return { id, locale, t }; };

const CRITERIA: Record<string, [string, string]> = {
  inventory_complete: ['File inventory is complete for the Work Orders', 'Inventaris file lengkap sesuai Work Order'],
  metadata_complete: ['Technical metadata is complete', 'Metadata teknis lengkap'],
  annotation_complete: ['Annotation output matches what was ordered', 'Output anotasi sesuai yang dipesan'],
  rights_manifest_consistent: ['Rights manifest is consistent with the files', 'Manifest hak konsisten dengan file'],
  license_matches_work_orders: ['License terms match the Work Orders', 'Ketentuan lisensi sesuai Work Order'],
};
const OPTIONS: Record<string, [string, string, string][]> = {
  ownership_basis: [['created_by_contributor', 'I recorded it myself', 'Saya merekam sendiri'], ['licensed_from_rights_holder', 'Licensed from the rights holder', 'Dilisensikan dari pemegang hak'],
    ['employer_or_client_owned', 'Owned by employer or client (authorized)', 'Milik pemberi kerja/klien (berwenang)']],
  participant_consent: [['no_identifiable_participants', 'No identifiable participants', 'Tidak ada partisipan yang dapat dikenali'], ['obtained', 'Participant consent obtained', 'Persetujuan partisipan diperoleh']],
  bystander_handling: [['none_identifiable', 'No identifiable bystanders', 'Tidak ada orang sekitar yang dapat dikenali'], ['consent_obtained', 'Bystander consent obtained', 'Persetujuan orang sekitar diperoleh'],
    ['redacted', 'Bystanders redacted', 'Orang sekitar telah diredaksi']],
  location_data: [['none', 'No location data', 'Tanpa data lokasi'], ['removed', 'Location data removed', 'Data lokasi dihapus'], ['permitted_by_terms', 'Permitted by the Work Order terms', 'Diizinkan oleh ketentuan Work Order']],
  site_permission: [['not_required', 'Site permission not required', 'Izin lokasi tidak diperlukan'], ['obtained', 'Site/employer permission obtained', 'Izin lokasi/pemberi kerja diperoleh']],
};
const EVIDENCE_TYPES: [string, string, string][] = [['participant_consent_form', 'Participant consent form', 'Formulir persetujuan partisipan'], ['bystander_consent', 'Bystander consent', 'Persetujuan orang sekitar'],
  ['site_permission', 'Site permission', 'Izin lokasi'], ['license_agreement', 'License agreement', 'Perjanjian lisensi'], ['employer_authorization', 'Employer authorization', 'Otorisasi pemberi kerja'], ['other', 'Other', 'Lainnya']];

async function downloadManifest(packageId: string, kind: string, format: 'json' | 'csv') {
  const res = await fetch(`/api/v1/delivery/packages/${packageId}/manifests/${kind}?format=${format}`, { credentials: 'same-origin' });
  if (!res.ok) { const p = await res.json().catch(() => ({})); throw new Error(p?.error?.message || 'Download failed'); }
  const blob = await res.blob(); const url = URL.createObjectURL(blob);
  const a = document.createElement('a'); a.href = url; a.download = `${kind}-${packageId.slice(0, 8)}.${format}`; a.click(); URL.revokeObjectURL(url);
}

// ------------------------------------------------------------------------------------------- contributor rights
const DeclarationForm: React.FC<{ item: RightsMedia; onDone: () => void }> = ({ item, onDone }) => {
  const { t, id } = useT();
  const [f, setF] = useState({ ownership_basis: 'created_by_contributor', participant_consent: 'no_identifiable_participants', bystander_handling: 'none_identifiable',
    location_data: 'none', site_permission: 'not_required', sensitive_environment: false, contributor_grant: false, statement: '' });
  const [evidence, setEvidence] = useState<{ type: string; document_id: string; description: string; label: string }[]>([]); const [evType, setEvType] = useState('participant_consent_form');
  const [docs, setDocs] = useState<{ id: string; evidence_type: string; document_version: number; original_filename: string; scan_result: string; usable_as_rights_evidence: boolean }[]>([]);
  const loadDocs = useCallback(async () => { try { setDocs((await egvoxApi<{ items: typeof docs }>('/freelancer/portfolio/rights-documents')).items || []); } catch { setDocs([]); } }, []);
  useEffect(() => { let active = true; void (async () => { if (active) await loadDocs(); })(); return () => { active = false; }; }, [loadDocs]);
  const [busy, setBusy] = useState(false); const [error, setError] = useState('');
  const sel = (key: keyof typeof OPTIONS, label: string) => <label className="text-xs font-semibold">{label}<select value={String(f[key as keyof typeof f])}
    onChange={(e) => setF({ ...f, [key]: e.target.value })} className={input}>{OPTIONS[key].map(([v, en, idn]) => <option key={v} value={v}>{id ? idn : en}</option>)}</select></label>;
  // Phase 17: evidence is stored privately and malware-scanned; the declaration references the stored document.
  const addEvidence = async (file: File | undefined) => { if (!file) return; setError(''); try { const body = new FormData(); body.set('file', file);
      const kind = evType === 'license_agreement' ? 'license' : evType === 'employer_authorization' || evType === 'site_permission' ? 'authorization' : evType === 'other' ? 'other' : 'consent';
      const r = await egvoxApi<{ id: string; scan_result: string }>('/freelancer/portfolio/rights-documents?evidence_type=' + kind, { method: 'POST', body });
      await loadDocs();
      if (r.scan_result === 'clean') setEvidence((ev) => [...ev, { type: evType, document_id: r.id, description: file.name.slice(0, 120), label: file.name }]);
      else setError(t('The document was stored but could not be malware-scanned yet; it can be attached after the scan passes.', 'Dokumen tersimpan tetapi belum dapat dipindai malware; dokumen dapat dilampirkan setelah lolos pemindaian.')); }
    catch (e) { setError(errorText(e, t('Evidence upload failed', 'Upload bukti gagal'))); } };
  const attach = (docId: string) => { const d = docs.find((x) => x.id === docId); if (d && !evidence.some((e) => e.document_id === docId)) setEvidence((ev) => [...ev, { type: evType, document_id: d.id, description: '', label: `${d.original_filename} v${d.document_version}` }]); };
  const submit = async () => { setBusy(true); setError(''); try { await post('/freelancer/rights/declarations', { ...f, media_version_id: item.media_version_id, evidence: evidence.map(({ type, document_id, description }) => ({ type, document_id, description })) }); onDone(); }
    catch (e) { setError(errorText(e, t('Declaration failed', 'Deklarasi gagal'))); } finally { setBusy(false); } };
  return <div className="mt-3 rounded-xl border border-[var(--egvox-border-default)] p-3">
    <div className="grid gap-3 md:grid-cols-2">{sel('ownership_basis', t('Ownership', 'Kepemilikan'))}{sel('participant_consent', t('Participants', 'Partisipan'))}
      {sel('bystander_handling', t('Bystanders', 'Orang sekitar'))}{sel('location_data', t('Location data', 'Data lokasi'))}{sel('site_permission', t('Site permission', 'Izin lokasi'))}
      <label className="flex items-center gap-2 text-xs font-semibold"><input type="checkbox" checked={f.sensitive_environment} onChange={(e) => setF({ ...f, sensitive_environment: e.target.checked })} />
        {t('Recorded in a sensitive environment (home, workplace, health)', 'Direkam di lingkungan sensitif (rumah, tempat kerja, kesehatan)')}</label></div>
    <div className="mt-3 rounded-lg bg-[var(--egvox-bg-subtle)] p-3 text-xs">
      <p className="font-semibold">{t('Evidence documents', 'Dokumen bukti')}</p>
      <p className="mt-1 text-[var(--egvox-text-muted)]">{t('Documents are stored privately (PDF, JPEG or PNG up to 10 MiB), malware-scanned and shown only to you and an independent EgvoX rights reviewer. Storing a document does not prove rights; the reviewer decides.',
        'Dokumen disimpan secara privat (PDF, JPEG atau PNG hingga 10 MiB), dipindai malware dan hanya ditampilkan kepada Anda serta reviewer hak EgvoX yang independen. Menyimpan dokumen bukan bukti hak; reviewer yang memutuskan.')}</p>
      <div className="mt-2 flex flex-wrap items-center gap-2"><select value={evType} onChange={(e) => setEvType(e.target.value)} className="rounded-lg border bg-[var(--egvox-bg-canvas)] p-1.5">
        {EVIDENCE_TYPES.map(([v, en, idn]) => <option key={v} value={v}>{id ? idn : en}</option>)}</select>
        <input type="file" accept="application/pdf,image/jpeg,image/png" onChange={(e) => void addEvidence(e.target.files?.[0])} className="text-xs" />
        {docs.some((d) => d.usable_as_rights_evidence) && <select value="" onChange={(e) => attach(e.target.value)} className="rounded-lg border bg-[var(--egvox-bg-canvas)] p-1.5">
          <option value="">{t('or attach a stored document', 'atau lampirkan dokumen tersimpan')}</option>{docs.filter((d) => d.usable_as_rights_evidence).map((d) => <option key={d.id} value={d.id}>{d.original_filename} v{d.document_version}</option>)}</select>}</div>
      {evidence.map((ev, i) => <p key={i} className="mt-1 text-[11px]">{ev.type} · {ev.label} <button type="button" className="text-[#C43D3D]" onClick={() => setEvidence(evidence.filter((_, j) => j !== i))}>{t('remove', 'hapus')}</button></p>)}
    </div>
    <label className="mt-3 block text-xs font-semibold">{t('Statement', 'Pernyataan')}<textarea value={f.statement} onChange={(e) => setF({ ...f, statement: e.target.value })} rows={3} className={input}
      placeholder={t('Describe how the footage was recorded and how consent was obtained.', 'Jelaskan bagaimana rekaman dibuat dan bagaimana persetujuan diperoleh.')} /></label>
    <label className="mt-2 flex items-start gap-2 text-xs"><input type="checkbox" checked={f.contributor_grant} onChange={(e) => setF({ ...f, contributor_grant: e.target.checked })} className="mt-0.5" />
      <span>{t('I grant EgvoX the right to process this media operationally (storage, QA, packaging, delivery) under the Work Order. Upload does not transfer ownership.',
        'Saya memberi EgvoX hak memproses media ini secara operasional (penyimpanan, QA, pengemasan, pengiriman) berdasarkan Work Order. Upload tidak mengalihkan kepemilikan.')}</span></label>
    <Notice error={error} />
    <button type="button" disabled={busy || !f.contributor_grant || f.statement.trim().length < 20} onClick={() => void submit()} className={primaryBtn + ' mt-3'}>{t('Submit declaration', 'Kirim deklarasi')}</button>
  </div>;
};

export const FreelancerRightsView: React.FC = () => {
  const { t } = useT();
  const [items, setItems] = useState<RightsMedia[] | null>(null); const [open, setOpen] = useState(''); const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const [revoke, setRevoke] = useState<{ id: string; reason: string } | null>(null);
  const load = useCallback(async () => { try { setItems((await egvoxApi<{ items: RightsMedia[] }>('/freelancer/rights/media')).items || []); } catch (e) { setError(errorText(e, t('Unable to load rights', 'Tidak dapat memuat hak'))); setItems([]); } }, [t]);
  useEffect(() => { let active = true; void (async () => { if (active) await load(); })(); return () => { active = false; }; }, [load]);
  const doRevoke = async () => { if (!revoke) return; try { await post(`/rights/declarations/${revoke.id}/revoke`, { reason: revoke.reason }); setRevoke(null); setNotice(t('Consent revoked. Affected deliveries are blocked.', 'Persetujuan dicabut. Pengiriman terkait diblokir.')); await load(); }
    catch (e) { setError(errorText(e, t('Revocation failed', 'Pencabutan gagal'))); } };
  if (!items) return <LoadingBlock />;
  return <section className={card}>
    <h2 className="font-bold">{t('Rights & consent for accepted media', 'Hak & persetujuan untuk media yang diterima')}</h2>
    <p className="mt-1 text-sm text-[var(--egvox-text-secondary)]">{t('Accepted footage can be delivered only after an independent EgvoX rights reviewer verifies your declaration. You can revoke consent at any time; deliveries that include the file are then blocked.',
      'Rekaman yang diterima hanya dapat dikirim setelah reviewer hak EgvoX yang independen memverifikasi deklarasi Anda. Anda dapat mencabut persetujuan kapan saja; pengiriman yang memuat file tersebut akan diblokir.')}</p>
    <Notice error={error} notice={notice} />
    {!items.length && <p className="mt-4 rounded-xl border border-dashed p-5 text-center text-sm text-[var(--egvox-text-muted)]">{t('No QA-accepted media yet.', 'Belum ada media yang diterima QA.')}</p>}
    <div className="mt-3 space-y-2">{items.map((m) => <div key={m.media_version_id} className="rounded-xl border border-[var(--egvox-border-default)] p-3">
      <div className="flex flex-wrap items-center justify-between gap-2 text-sm"><div><p className="font-semibold">{m.title} · v{m.version}</p><p className="text-xs text-[var(--egvox-text-muted)]">{m.work_order_code} · <StatusPill value={m.media_status} /></p></div>
        <div className="flex items-center gap-2">{m.declaration_status ? <StatusPill value={m.declaration_status} /> : <span className="text-xs text-[var(--egvox-text-muted)]">{t('Not declared', 'Belum dideklarasikan')}</span>}
          {(!m.declaration_status || ['rejected', 'revoked', 'superseded'].includes(m.declaration_status)) && <button type="button" className={secondaryBtn} onClick={() => setOpen(open === m.media_version_id ? '' : m.media_version_id)}>{t('Declare rights', 'Deklarasikan hak')}</button>}
          {m.declaration_status === 'verified' && m.declaration_id && <button type="button" className={secondaryBtn + ' text-[#C43D3D]'} onClick={() => setRevoke({ id: m.declaration_id!, reason: '' })}>{t('Revoke consent', 'Cabut persetujuan')}</button>}</div></div>
      {m.declaration_status === 'rejected' && m.review_notes && <p className="mt-2 text-xs text-[#C43D3D]">{t('Reviewer notes', 'Catatan reviewer')}: {m.review_notes}</p>}
      {revoke && revoke.id === m.declaration_id && <div className="mt-2 flex flex-wrap gap-2"><input value={revoke.reason} onChange={(e) => setRevoke({ ...revoke, reason: e.target.value })} className={input + ' mt-0 flex-1'}
        placeholder={t('Reason (at least 10 characters)', 'Alasan (minimal 10 karakter)')} /><button type="button" disabled={revoke.reason.trim().length < 10} onClick={() => void doRevoke()} className={secondaryBtn}>{t('Confirm', 'Konfirmasi')}</button></div>}
      {open === m.media_version_id && <DeclarationForm item={m} onDone={() => { setOpen(''); setNotice(t('Declaration submitted for independent review.', 'Deklarasi dikirim untuk review independen.')); void load(); }} />}
    </div>)}</div>
  </section>;
};

// ------------------------------------------------------------------------------------------- vendor delivery
const PackageDetailView: React.FC<{ packageId: string; orgId: string; onChanged: () => void }> = ({ packageId, orgId, onChanged }) => {
  const { t, id } = useT();
  const [d, setD] = useState<PackageDetail | null>(null); const [cands, setCands] = useState<Candidate[]>([]); const [sel, setSel] = useState<string[]>([]);
  const [members, setMembers] = useState<{ user_id: string; display_name: string | null; role_id: string }[]>([]); const [grant, setGrant] = useState({ user: '', days: 7, max: 50, basis: '' });
  const [crit, setCrit] = useState<Record<string, boolean>>({}); const [notes, setNotes] = useState(''); const [error, setError] = useState(''); const [notice, setNotice] = useState(''); const [busy, setBusy] = useState(false);
  const load = useCallback(async () => { const p = await egvoxApi<PackageDetail>('/delivery/packages/' + packageId); setD(p);
    if (p.can_manage && p.status === 'draft') setCands((await egvoxApi<{ items: Candidate[] }>(`/vendor/projects/${p.project_id}/delivery/candidates`)).items || []);
    if (p.can_manage) setMembers((await egvoxApi<{ items: { user_id: string; display_name: string | null; role_id: string; status: string }[] }>(`/organizations/${orgId}/members`)).items.filter((m) => m.status === 'active'));
    setCrit(Object.fromEntries(p.criteria.map((c) => [c, false]))); }, [packageId, orgId]);
  useEffect(() => { let active = true; void (async () => { try { if (active) await load(); } catch (e) { if (active) setError(errorText(e, t('Unable to load package', 'Tidak dapat memuat paket'))); } })(); return () => { active = false; }; }, [load, t]);
  const act = async (fn: () => Promise<unknown>, ok: string) => { setBusy(true); setError(''); setNotice(''); try { await fn(); setNotice(ok); await load(); onChanged(); } catch (e) { setError(errorText(e, t('Action failed', 'Aksi gagal'))); } finally { setBusy(false); } };
  if (!d) return <div className="mt-3"><Notice error={error} /><LoadingBlock /></div>;
  const included = new Set(d.files.map((f) => f.media_version_id));
  const download = async (fileId: string) => { try { const r = await post<{ url: string }>(`/delivery/packages/${d.id}/files/${fileId}/download-url`, {}); window.open(r.url, '_blank', 'noopener'); await load(); }
    catch (e) { setError(errorText(e, t('Download not permitted', 'Unduhan tidak diizinkan'))); } };
  return <div className="mt-3 space-y-3 rounded-xl border border-[var(--egvox-border-default)] p-4">
    <div className="flex flex-wrap items-start justify-between gap-2"><div><h3 className="font-bold">{d.title} · v{d.version}</h3><p className="text-xs text-[var(--egvox-text-muted)]">{d.project_title} · {d.file_count || d.files.length} {t('files', 'file')} · {mb(d.total_bytes || d.files.reduce((s, f) => s + f.size_bytes, 0))}</p></div><StatusPill value={d.status} /></div>
    <dl className="grid gap-2 text-xs sm:grid-cols-2 lg:grid-cols-5">{(['license', 'territory', 'duration', 'permitted_use', 'ai_training'] as const).map((k) => <div key={k}><dt className="text-[var(--egvox-text-muted)]">{({ license: t('License', 'Lisensi'), territory: t('Territory', 'Wilayah'), duration: t('Duration', 'Durasi'), permitted_use: t('Permitted use', 'Penggunaan diizinkan'), ai_training: t('AI training', 'Pelatihan AI') })[k]}</dt><dd className="font-semibold">{String(d.license_terms[k] ?? '—')}</dd></div>)}</dl>
    {d.rights_blocked > 0 && <p className="rounded-lg bg-[#C43D3D]/10 p-2 text-xs text-[#C43D3D]">{t(`${d.rights_blocked} file(s) lost verified rights. They cannot be delivered or accepted.`, `${d.rights_blocked} file kehilangan hak terverifikasi. File tersebut tidak dapat dikirim atau diterima.`)}</p>}
    <Notice error={error} notice={notice} />
    <div className="max-h-72 overflow-auto"><table className="w-full text-left text-xs"><thead><tr className="text-[var(--egvox-text-muted)]"><th className="py-1">{t('File', 'File')}</th><th>Work Order</th><th>SHA-256</th><th>{t('Size', 'Ukuran')}</th><th>{t('Annotation', 'Anotasi')}</th><th>{t('Rights', 'Hak')}</th><th /></tr></thead>
      <tbody>{d.files.map((f) => <tr key={f.id} className="border-t border-[var(--egvox-border-default)]"><td className="py-1.5">{f.file_name}</td><td>{f.work_order_code}</td><td className="font-mono">{f.sha256.slice(0, 12)}…</td><td>{mb(f.size_bytes)}</td><td>{f.annotation_task_count}</td><td><StatusPill value={f.rights_status} /></td>
        <td className="text-right">{d.status === 'draft' && d.can_manage && <button type="button" className="text-[#C43D3D]" onClick={() => void act(() => egvoxApi(`/delivery/packages/${d.id}/files/${f.id}`, { method: 'DELETE' }), t('File removed.', 'File dihapus.'))}>{t('Remove', 'Hapus')}</button>}
          {d.my_grant_id && ['delivered', 'accepted', 'changes_requested'].includes(d.status) && <button type="button" className="font-semibold text-[#027F86]" onClick={() => void download(f.id)}>{t('Download', 'Unduh')}</button>}</td></tr>)}</tbody></table>
      {!d.files.length && <p className="p-3 text-center text-xs text-[var(--egvox-text-muted)]">{t('No files yet.', 'Belum ada file.')}</p>}</div>
    {d.status === 'draft' && d.can_manage && <div className="rounded-lg bg-[var(--egvox-bg-subtle)] p-3">
      <p className="text-xs font-semibold">{t('Add QA-accepted media with verified rights', 'Tambahkan media yang diterima QA dengan hak terverifikasi')}</p>
      <div className="mt-2 max-h-48 space-y-1 overflow-auto text-xs">{cands.filter((c) => !included.has(c.media_version_id)).map((c) => <label key={c.media_version_id} className="flex items-center gap-2">
        <input type="checkbox" disabled={!c.packageable} checked={sel.includes(c.media_version_id)} onChange={(e) => setSel(e.target.checked ? [...sel, c.media_version_id] : sel.filter((x) => x !== c.media_version_id))} />
        <span>{c.title} v{c.version} · {c.work_order_code} · {c.annotation_tasks} {t('annotation tasks', 'tugas anotasi')}</span>{!c.packageable && <span className="text-[#C43D3D]">{c.license_terms ? (c.rights_status ? t(`rights ${c.rights_status}`, `hak ${c.rights_status}`) : t('rights not declared', 'hak belum dideklarasikan')) : t('Work Order rights terms incomplete', 'ketentuan hak Work Order belum lengkap')}</span>}</label>)}
        {!cands.length && <p className="text-[var(--egvox-text-muted)]">{t('No QA-accepted media in this project yet.', 'Belum ada media yang diterima QA pada project ini.')}</p>}</div>
      <div className="mt-2 flex flex-wrap gap-2"><button type="button" disabled={busy || !sel.length} className={secondaryBtn} onClick={() => void act(async () => { const r = await post<{ added: string[]; skipped: { reason: string }[] }>(`/delivery/packages/${d.id}/files`, { media_version_ids: sel }); setSel([]);
        if (r.skipped.length) setError(t(`${r.skipped.length} file(s) skipped: `, `${r.skipped.length} file dilewati: `) + r.skipped.map((s) => s.reason).join(', ')); }, t('Files added.', 'File ditambahkan.'))}>{t('Add selected', 'Tambahkan terpilih')}</button>
        <button type="button" disabled={busy || !d.files.length} className={primaryBtn} onClick={() => void act(() => post(`/delivery/packages/${d.id}/validate`, {}, true), t('Package validated and frozen with manifests.', 'Paket divalidasi dan dibekukan dengan manifest.'))}>{t('Validate & freeze', 'Validasi & bekukan')}</button>
        <button type="button" disabled={busy} className={secondaryBtn} onClick={() => void act(() => post(`/delivery/packages/${d.id}/cancel`, { reason: 'Canceled by organization' }), t('Package canceled.', 'Paket dibatalkan.'))}>{t('Cancel draft', 'Batalkan draf')}</button></div></div>}
    {d.manifests.length > 0 && <div><p className="text-xs font-semibold">{t('Manifests', 'Manifest')}</p><div className="mt-1 flex flex-wrap gap-2 text-xs">{d.manifests.map((m) => <span key={m.kind} className="inline-flex items-center gap-1 rounded-lg border px-2 py-1">
      <button type="button" className="font-semibold text-[#027F86]" onClick={() => void downloadManifest(d.id, m.kind, 'json').catch((e) => setError(errorText(e, t('Download failed', 'Unduhan gagal'))))}>{({ dataset: t('Dataset', 'Dataset'), inventory: t('Inventory', 'Inventaris'), metadata: t('Metadata', 'Metadata'), annotation: t('Annotation', 'Anotasi'), rights: t('Rights', 'Hak') } as Record<string, string>)[m.kind]}</button>
      {m.kind === 'inventory' && <button type="button" className="text-[#027F86]" onClick={() => void downloadManifest(d.id, 'inventory', 'csv').catch((e) => setError(errorText(e, t('Download failed', 'Unduhan gagal'))))}>CSV</button>}
      <span className="font-mono text-[10px] text-[var(--egvox-text-muted)]">{m.sha256.slice(0, 10)}…</span></span>)}</div></div>}
    {d.status === 'validated' && d.can_manage && <div className="flex flex-wrap gap-2"><button type="button" disabled={busy} className={primaryBtn} onClick={() => void act(() => post(`/delivery/packages/${d.id}/deliver`, {}), t('Package delivered to the organization for acceptance.', 'Paket dikirim ke organisasi untuk diterima.'))}>{t('Deliver package', 'Kirim paket')}</button>
      <button type="button" disabled={busy} className={secondaryBtn} onClick={() => void act(() => post(`/delivery/packages/${d.id}/cancel`, { reason: 'Canceled by organization' }), t('Package canceled.', 'Paket dibatalkan.'))}>{t('Cancel', 'Batalkan')}</button></div>}
    {d.can_manage && d.status === 'delivered' && <EnterpriseDeliverySubmit packageId={d.id} orgId={orgId} onDone={() => { void load(); onChanged(); }} />}
    {d.can_manage && ['delivered', 'accepted', 'changes_requested'].includes(d.status) && <div className="rounded-lg bg-[var(--egvox-bg-subtle)] p-3 text-xs">
      <p className="font-semibold">{t('Download grants', 'Grant unduhan')}</p>
      <div className="mt-2 flex flex-wrap items-end gap-2"><label className="font-semibold">{t('Member', 'Anggota')}<select value={grant.user} onChange={(e) => setGrant({ ...grant, user: e.target.value })} className={input}><option value="">{t('Select member', 'Pilih anggota')}</option>
        {members.map((m) => <option key={m.user_id} value={m.user_id}>{m.display_name || m.user_id.slice(0, 8)} · {m.role_id}</option>)}</select></label>
        <label className="font-semibold">{t('Days (max 30)', 'Hari (maks 30)')}<input type="number" min={1} max={30} value={grant.days} onChange={(e) => setGrant({ ...grant, days: Number(e.target.value) })} className={input + ' w-24'} /></label>
        <label className="font-semibold">{t('Max downloads', 'Maks unduhan')}<input type="number" min={1} max={10000} value={grant.max} onChange={(e) => setGrant({ ...grant, max: Number(e.target.value) })} className={input + ' w-28'} /></label>
        <label className="font-semibold">{t('Cross-border transfer basis (if required)', 'Dasar transfer lintas negara (jika diwajibkan)')}<input value={grant.basis} maxLength={500} placeholder={t('e.g. data transfer agreement ref.', 'mis. ref. perjanjian transfer data')} onChange={(e) => setGrant({ ...grant, basis: e.target.value })} className={input + ' w-64'} /></label>
        <button type="button" disabled={busy || !grant.user} className={secondaryBtn} onClick={() => void act(() => post(`/delivery/packages/${d.id}/grants`, { grantee_user_id: grant.user, expires_in_days: grant.days, max_downloads: grant.max, transfer_basis: grant.basis.trim() || null }), t('Grant issued.', 'Grant diterbitkan.'))}>{t('Issue grant', 'Terbitkan grant')}</button></div>
      {d.grants.map((g) => <p key={g.id} className="mt-1">{g.grantee_name || g.grantee_user_id.slice(0, 8)} · {g.downloads_used}/{g.max_downloads} · {t('expires', 'kedaluwarsa')} {new Date(g.expires_at).toLocaleString()} · <StatusPill value={g.status} />
        {g.status === 'active' && <button type="button" className="ml-2 text-[#C43D3D]" onClick={() => void act(() => post(`/delivery/grants/${g.id}/revoke`, { reason: '' }), t('Grant revoked.', 'Grant dicabut.'))}>{t('Revoke', 'Cabut')}</button>}</p>)}</div>}
    {d.can_accept && <div className="rounded-lg border border-[#027F86]/40 p-3 text-xs">
      <p className="font-semibold">{t('Package acceptance', 'Penerimaan paket')}</p>
      <div className="mt-2 space-y-1">{d.criteria.map((c) => <label key={c} className="flex items-center gap-2"><input type="checkbox" checked={!!crit[c]} onChange={(e) => setCrit({ ...crit, [c]: e.target.checked })} />{id ? CRITERIA[c]?.[1] : CRITERIA[c]?.[0]}</label>)}</div>
      <textarea value={notes} onChange={(e) => setNotes(e.target.value)} rows={2} className={input} placeholder={t('Notes (required when requesting changes)', 'Catatan (wajib saat meminta perubahan)')} />
      <div className="mt-2 flex flex-wrap gap-2"><button type="button" disabled={busy || !d.criteria.every((c) => crit[c])} className={primaryBtn} onClick={() => void act(() => post(`/delivery/packages/${d.id}/acceptance`, { decision: 'accepted', criteria_results: d.criteria.map((c) => ({ criterion: c, met: true })), notes }, true), t('Package accepted.', 'Paket diterima.'))}>{t('Accept package', 'Terima paket')}</button>
        <button type="button" disabled={busy || d.criteria.every((c) => crit[c]) || notes.trim().length < 10} className={secondaryBtn} onClick={() => void act(() => post(`/delivery/packages/${d.id}/acceptance`, { decision: 'changes_requested', criteria_results: d.criteria.map((c) => ({ criterion: c, met: !!crit[c] })), notes }, true), t('Changes requested.', 'Perubahan diminta.'))}>{t('Request changes', 'Minta perubahan')}</button></div></div>}
    {d.acceptance && <div className="text-xs"><p className="font-semibold">{t('Decision', 'Keputusan')}: <StatusPill value={d.acceptance.decision} /> · {new Date(d.acceptance.created_at).toLocaleString()}</p>{d.acceptance.notes && <p className="mt-1">{d.acceptance.notes}</p>}</div>}
    {d.status === 'changes_requested' && d.can_manage && <button type="button" disabled={busy} className={primaryBtn} onClick={() => void act(() => post(`/delivery/packages/${d.id}/new-version`, {}), t('New draft version created with the files that still pass the rights gate.', 'Versi draf baru dibuat dengan file yang masih lolos rights gate.'))}>{t('Create new version', 'Buat versi baru')}</button>}
  </div>;
};

export const VendorDeliveryView: React.FC = () => {
  const { t, id } = useT();
  const [org, setOrg] = useState<{ id: string } | null>(null); const [rows, setRows] = useState<PackageRow[] | null>(null); const [projects, setProjects] = useState<{ id: string; title: string }[]>([]);
  const [project, setProject] = useState(''); const [licenses, setLicenses] = useState<License[]>([]); const [form, setForm] = useState({ title: '', description: '', lic: 0, ai: 'not_specified' });
  const [open, setOpen] = useState(''); const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const loadRows = useCallback(async (orgId: string) => setRows((await egvoxApi<{ items: PackageRow[] }>(`/vendor/organizations/${orgId}/packages`)).items || []), []);
  useEffect(() => { let active = true; void (async () => { try { const v = await activeVendorOrg(); if (!active) return; if (!v) { setRows([]); return; } setOrg(v); await loadRows(v.id);
    const p = await egvoxApi<{ items: { id: string; title: string }[] }>(`/vendor/projects?organization_id=${v.id}&limit=100`); if (active) { setProjects(p.items || []); setProject(p.items?.[0]?.id || ''); } }
    catch (e) { if (active) { setError(errorText(e, t('Unable to load deliveries', 'Tidak dapat memuat pengiriman'))); setRows([]); } } })(); return () => { active = false; }; }, [loadRows, t]);
  useEffect(() => { if (!project) return; let active = true; void egvoxApi<{ license_options: License[] }>(`/vendor/projects/${project}/delivery/candidates`).then((r) => { if (active) setLicenses(r.license_options || []); }).catch(() => { if (active) setLicenses([]); }); return () => { active = false; }; }, [project]);
  const create = async () => { setError(''); try { const lic = licenses[form.lic]; const r = await post<{ id: string }>(`/vendor/projects/${project}/packages`, { title: form.title, description: form.description, license_terms: { ...lic, ai_training: form.ai } });
    setOpen(r.id); setForm({ ...form, title: '', description: '' }); setNotice(t('Draft package created.', 'Paket draf dibuat.')); if (org) await loadRows(org.id); } catch (e) { setError(errorText(e, t('Unable to create package', 'Tidak dapat membuat paket'))); } };
  if (!rows) return <LoadingBlock />;
  if (!org) return <section className={card}><p className="text-sm">{t('Select an active Vendor organization to manage deliveries.', 'Pilih organisasi Vendor aktif untuk mengelola pengiriman.')}</p></section>;
  return <div className="space-y-4">
    <section className={card}><h2 className="font-bold">{t('Dataset packaging & delivery', 'Pengemasan & pengiriman dataset')}</h2>
      <p className="mt-1 text-sm text-[var(--egvox-text-secondary)]">{t('Packages contain only QA-accepted media whose rights were verified by an independent EgvoX reviewer and whose Work Order license matches the package license. Validated versions are immutable; changes create a new version.',
        'Paket hanya memuat media yang diterima QA, haknya diverifikasi reviewer EgvoX yang independen, dan lisensi Work Order-nya sama dengan lisensi paket. Versi tervalidasi tidak dapat diubah; perubahan membuat versi baru.')}</p>
      <Notice error={error} notice={notice} />
      <div className="mt-3 grid gap-3 md:grid-cols-2">
        <label className="text-xs font-semibold">{t('Project', 'Project')}<select value={project} onChange={(e) => setProject(e.target.value)} className={input}>{projects.map((p) => <option key={p.id} value={p.id}>{p.title}</option>)}</select></label>
        <label className="text-xs font-semibold">{t('License (from Work Order rights terms)', 'Lisensi (dari ketentuan hak Work Order)')}<select value={form.lic} onChange={(e) => setForm({ ...form, lic: Number(e.target.value) })} className={input}>
          {licenses.map((l, i) => <option key={i} value={i}>{l.license} · {l.territory} · {l.duration} · {l.permitted_use}</option>)}</select></label>
        <label className="text-xs font-semibold">{t('Package title', 'Judul paket')}<input value={form.title} onChange={(e) => setForm({ ...form, title: e.target.value })} className={input} /></label>
        <label className="text-xs font-semibold">{t('AI training permission', 'Izin pelatihan AI')}<select value={form.ai} onChange={(e) => setForm({ ...form, ai: e.target.value })} className={input}>
          <option value="not_specified">{t('Not specified', 'Tidak ditentukan')}</option><option value="not_granted">{t('Not granted', 'Tidak diberikan')}</option><option value="granted">{t('Granted', 'Diberikan')}</option></select></label>
        <label className="text-xs font-semibold md:col-span-2">{t('Description', 'Deskripsi')}<textarea value={form.description} onChange={(e) => setForm({ ...form, description: e.target.value })} rows={2} className={input} /></label></div>
      {!licenses.length && project && <p className="mt-2 text-xs text-[var(--egvox-text-muted)]">{t('No Work Order with complete rights terms in this project yet.', 'Belum ada Work Order dengan ketentuan hak lengkap pada project ini.')}</p>}
      <button type="button" disabled={!project || !licenses.length || form.title.trim().length < 3} onClick={() => void create()} className={primaryBtn + ' mt-3'}>{t('Create draft package', 'Buat paket draf')}</button></section>
    <section className={card}><h2 className="font-bold">{t('Packages', 'Paket')}</h2>
      {!rows.length && <p className="mt-3 rounded-xl border border-dashed p-5 text-center text-sm text-[var(--egvox-text-muted)]">{t('No dataset packages yet.', 'Belum ada paket dataset.')}</p>}
      <div className="mt-3 space-y-2">{rows.map((r) => <div key={r.id}><button type="button" onClick={() => setOpen(open === r.id ? '' : r.id)} className="flex w-full flex-wrap items-center justify-between gap-2 rounded-xl border border-[var(--egvox-border-default)] p-3 text-left text-sm hover:bg-[var(--egvox-bg-subtle)]">
        <span><span className="font-semibold">{r.title} · v{r.version}</span><span className="block text-xs text-[var(--egvox-text-muted)]">{r.project_title} · {r.file_count} {id ? 'file' : 'files'} · {mb(r.total_bytes)}</span></span><StatusPill value={r.status} /></button>
        {open === r.id && <PackageDetailView packageId={r.id} orgId={org.id} onChanged={() => void loadRows(org.id)} />}</div>)}</div></section>
  </div>;
};

// ------------------------------------------------------------------------------------------- platform rights review
type Declaration = { id: string; status: string; ownership_basis: string; participant_consent: string; bystander_handling: string; location_data: string; site_permission: string;
  sensitive_environment: boolean; evidence: { type: string; sha256: string; description?: string; document_id?: string }[]; statement: string; review_notes: string | null; can_review: boolean;
  context: { work_order_code: string; organization_name: string; media_title: string; version: number; duration_ms: number | null; consent_duties: string;
    rights: License; qa_privacy: { decision: string; reason_codes: string[] }[] } };

export const RightsReviewView: React.FC = () => {
  const { t, id } = useT();
  const [status, setStatus] = useState('declared'); const [items, setItems] = useState<{ id: string; status: string; work_order_code: string; organization_name: string; media_title: string; conflict: boolean; created_at: string }[] | null>(null);
  const [open, setOpen] = useState<Declaration | null>(null); const [notes, setNotes] = useState(''); const [overview, setOverview] = useState<Record<string, number> | null>(null);
  const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const load = useCallback(async () => { try { setItems((await egvoxApi<{ items: [] }>(`/rights/review-queue?status=${status}`)).items || []); } catch (e) { setError(errorText(e, t('Unable to load rights reviews', 'Tidak dapat memuat review hak'))); setItems([]); }
    try { setOverview(await egvoxApi<Record<string, number>>('/admin/delivery/overview')); } catch { setOverview(null); } }, [status, t]);
  useEffect(() => { let active = true; void (async () => { if (active) await load(); })(); return () => { active = false; }; }, [load]);
  const label = (key: string, v: string) => { const o = OPTIONS[key]?.find((x) => x[0] === v); return o ? (id ? o[2] : o[1]) : v; };
  const decide = async (decision: 'verified' | 'rejected') => { if (!open) return; try { await post(`/rights/declarations/${open.id}/review`, { decision, notes }); setOpen(null); setNotes('');
    setNotice(decision === 'verified' ? t('Declaration verified.', 'Deklarasi diverifikasi.') : t('Declaration rejected.', 'Deklarasi ditolak.')); await load(); } catch (e) { setError(errorText(e, t('Review failed', 'Review gagal'))); } };
  if (!items) return <LoadingBlock />;
  return <div className="space-y-4">
    {overview && <section className="grid gap-3 sm:grid-cols-4">{[['rights_pending', t('Rights pending', 'Hak menunggu')], ['packages_awaiting_acceptance', t('Awaiting acceptance', 'Menunggu penerimaan')], ['packages_accepted', t('Packages accepted', 'Paket diterima')], ['rights_revoked', t('Rights revoked', 'Hak dicabut')]].map(([k, l]) =>
      <div key={k} className={card}><p className="text-xs text-[var(--egvox-text-muted)]">{l}</p><p className="mt-1 text-2xl font-bold tabular-nums">{overview[k] ?? 0}</p></div>)}</section>}
    <section className={card}><div className="flex flex-wrap items-center justify-between gap-2"><h2 className="font-bold">{t('Rights & consent review', 'Review hak & persetujuan')}</h2>
      <select value={status} onChange={(e) => setStatus(e.target.value)} className="rounded-lg border bg-[var(--egvox-bg-canvas)] p-2 text-xs">{['declared', 'verified', 'rejected', 'revoked'].map((s) => <option key={s} value={s}>{s}</option>)}</select></div>
      <p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{t('Reviewers must be independent of the contributor and the recruiting organization (enforced by the database).', 'Reviewer harus independen dari kontributor dan organisasi perekrut (ditegakkan oleh database).')}</p>
      <Notice error={error} notice={notice} />
      {!items.length && <p className="mt-3 rounded-xl border border-dashed p-5 text-center text-sm text-[var(--egvox-text-muted)]">{t('Nothing to review.', 'Tidak ada yang perlu direview.')}</p>}
      <div className="mt-3 space-y-2">{items.map((i) => <button type="button" key={i.id} onClick={() => void egvoxApi<Declaration>('/rights/declarations/' + i.id).then(setOpen).catch((e) => setError(errorText(e, t('Unable to load declaration', 'Tidak dapat memuat deklarasi'))))}
        className="flex w-full flex-wrap items-center justify-between gap-2 rounded-xl border border-[var(--egvox-border-default)] p-3 text-left text-sm hover:bg-[var(--egvox-bg-subtle)]">
        <span><span className="font-semibold">{i.media_title}</span><span className="block text-xs text-[var(--egvox-text-muted)]">{i.work_order_code} · {i.organization_name} · {new Date(i.created_at).toLocaleString()}</span></span>
        <span className="flex items-center gap-2">{i.conflict && <span className="text-xs text-[#C43D3D]">{t('Conflict of interest', 'Konflik kepentingan')}</span>}<StatusPill value={i.status} /></span></button>)}</div></section>
    {open && <section className={card}><div className="flex items-start justify-between"><h3 className="font-bold">{open.context.media_title} · v{open.context.version}</h3><button type="button" className={secondaryBtn} onClick={() => setOpen(null)}>{t('Close', 'Tutup')}</button></div>
      <dl className="mt-3 grid gap-2 text-xs sm:grid-cols-2">{([['ownership_basis', t('Ownership', 'Kepemilikan')], ['participant_consent', t('Participants', 'Partisipan')], ['bystander_handling', t('Bystanders', 'Orang sekitar')], ['location_data', t('Location data', 'Data lokasi')], ['site_permission', t('Site permission', 'Izin lokasi')]] as [string, string][]).map(([k, l]) =>
        <div key={k}><dt className="text-[var(--egvox-text-muted)]">{l}</dt><dd className="font-semibold">{label(k, String(open[k as keyof Declaration]))}</dd></div>)}
        <div><dt className="text-[var(--egvox-text-muted)]">{t('Sensitive environment', 'Lingkungan sensitif')}</dt><dd className="font-semibold">{open.sensitive_environment ? t('Yes', 'Ya') : t('No', 'Tidak')}</dd></div></dl>
      <p className="mt-3 text-xs"><span className="font-semibold">{t('Statement', 'Pernyataan')}:</span> {open.statement}</p>
      <div className="mt-2 text-xs"><p className="font-semibold">{t('Evidence fingerprints', 'Sidik bukti')}</p>{open.evidence.length ? open.evidence.map((e, i) => <p key={i} className="font-mono">{e.type} · {e.sha256.slice(0, 16)}… {e.document_id && <a className="ml-1 font-sans font-semibold text-[#027F86] underline" target="_blank" rel="noreferrer" href={`/api/v1/rights/declarations/${open.id}/evidence/${e.document_id}`}>{t('Open document', 'Buka dokumen')}</a>}</p>) : <p className="text-[var(--egvox-text-muted)]">—</p>}</div>
      <div className="mt-2 rounded-lg bg-[var(--egvox-bg-subtle)] p-2 text-xs"><p className="font-semibold">{t('Work Order rights terms', 'Ketentuan hak Work Order')} · {open.context.work_order_code}</p>
        <p>{open.context.rights?.license} · {open.context.rights?.territory} · {open.context.rights?.duration} · {open.context.rights?.permitted_use}</p>
        <p className="mt-1">{t('Consent duties', 'Kewajiban persetujuan')}: {String(open.context.consent_duties || '—')}</p>
        <p className="mt-1">{t('QA decisions', 'Keputusan QA')}: {open.context.qa_privacy.map((q) => q.decision + (q.reason_codes.length ? ` (${q.reason_codes.join(', ')})` : '')).join(' · ') || '—'}</p></div>
      {open.can_review && <><textarea value={notes} onChange={(e) => setNotes(e.target.value)} rows={2} className={input} placeholder={t('Notes (required for rejection)', 'Catatan (wajib untuk penolakan)')} />
        <div className="mt-2 flex gap-2"><button type="button" className={primaryBtn} onClick={() => void decide('verified')}>{t('Verify', 'Verifikasi')}</button>
          <button type="button" disabled={notes.trim().length < 10} className={secondaryBtn} onClick={() => void decide('rejected')}>{t('Reject', 'Tolak')}</button></div></>}
    </section>}
  </div>;
};
