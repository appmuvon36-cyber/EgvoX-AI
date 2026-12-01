'use client';
// Phase 17 — compliance block of the control plane (Master PRD Phase 17, §10.1–10.3). Every value comes from FastAPI:
// retention policies (configuration awaiting owner/legal review), retention sweeps, legal holds, data subject requests
// (identity verification, export, erasure, closure with documented retained records), evidence rescans, and the
// self-service privacy center. No legal conclusions are made by the UI.
import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { egvoxApi } from '@/lib/egvox-api';
import { useAppState } from '@/lib/hooks/useAppState';
import { card, input, LoadingBlock, Notice, primaryBtn, secondaryBtn, statusLabel, StatusPill } from './recruitment-ui';

const errorText = (e: unknown, fallback: string) => (e instanceof Error ? e.message : fallback);
const post = <T,>(path: string, body: unknown) => egvoxApi<T>(path, { method: 'POST', body: JSON.stringify(body) });
const useT = () => { const { locale } = useAppState(); const id = locale === 'id'; const t = useMemo(() => (en: string, idn: string) => (id ? idn : en), [id]); return { id, locale, t }; };
const TYPES: Record<string, [string, string]> = {
  access: ['Access to my data', 'Akses ke data saya'], correction: ['Correct my data', 'Koreksi data saya'], deletion: ['Delete my account and data', 'Hapus akun dan data saya'],
  restriction: ['Restrict processing', 'Batasi pemrosesan'], objection: ['Object to processing', 'Keberatan atas pemrosesan'], portability: ['Data portability (export)', 'Portabilitas data (ekspor)'],
  consent_withdrawal: ['Withdraw consent', 'Tarik persetujuan'],
};
const CATEGORY: Record<string, [string, string]> = {
  rejected_media: ['Rejected / rework media', 'Media ditolak / rework'], superseded_media: ['Superseded raw media', 'Media mentah yang tidak lagi dipakai'],
  rights_evidence: ['Rights & consent evidence', 'Bukti hak & persetujuan'], portfolio_media: ['Portfolio previews', 'Preview portfolio'],
  verification_documents: ['Verification documents', 'Dokumen verifikasi'], dsr_exports: ['Privacy export copies', 'Salinan ekspor privasi'],
  financial_records: ['Financial records', 'Catatan keuangan'], audit_logs: ['Audit logs', 'Log audit'],
};

type Policy = { category: string; description: string; retention_days: number; minimum_days: number; action: string; legal_basis: string; automated: boolean;
  review_status: string; version: number; approved_at: string | null; updated_at: string };
type Dsr = { id: string; code: string; request_type: string; jurisdiction: string; received_via: string; status: string; due_at: string; extended_due_at: string | null;
  overdue?: boolean; subject_name?: string | null; external_subject_reference?: string | null; description?: string; identity_verified_at?: string | null;
  outcome_summary?: string | null; exceptions?: { category: string; basis: string }[]; erasure_applied_at?: string | null; closed_at?: string | null;
  events?: { action: string; note: string; created_at: string }[]; exports?: { id: string; sha256: string; expires_at: string; purged_at: string | null }[];
  erasure_assessment?: { blocking: { category: string; basis: string }[]; retained: { category: string; basis: string }[] } | null };

// ------------------------------------------------------------------------------------------------ DSR detail
const DsrDetail: React.FC<{ id: string; onChanged: () => void }> = ({ id: rid, onChanged }) => {
  const { t, id, locale } = useT();
  const [d, setD] = useState<Dsr | null>(null); const [note, setNote] = useState(''); const [outcome, setOutcome] = useState('');
  const [error, setError] = useState(''); const [notice, setNotice] = useState(''); const [busy, setBusy] = useState(false);
  const load = useCallback(async () => setD(await egvoxApi<Dsr>('/compliance/dsr/' + rid)), [rid]);
  useEffect(() => { let a = true; void (async () => { try { if (a) await load(); } catch (e) { if (a) setError(errorText(e, t('Unable to load request', 'Tidak dapat memuat permintaan'))); } })(); return () => { a = false; }; }, [load, t]);
  const act = async (fn: () => Promise<unknown>, ok: string) => { setBusy(true); setError(''); setNotice(''); try { await fn(); setNotice(ok); await load(); onChanged(); } catch (e) { setError(errorText(e, t('Action failed', 'Aksi gagal'))); } finally { setBusy(false); } };
  if (!d) return <div className="mt-2"><Notice error={error} />{!error && <LoadingBlock />}</div>;
  const closed = Boolean(d.closed_at); const due = new Date(d.extended_due_at || d.due_at).toLocaleString(locale);
  return <div className="mt-2 space-y-2 rounded-xl border border-[var(--egvox-border-default)] p-3 text-xs">
    <div className="flex flex-wrap items-center justify-between gap-2"><span className="font-semibold">{d.code} · {(id ? TYPES[d.request_type]?.[1] : TYPES[d.request_type]?.[0]) || d.request_type} · {d.jurisdiction}</span><StatusPill value={d.status} /></div>
    <p>{d.subject_name || d.external_subject_reference} · {t('due', 'tenggat')} {due}{d.identity_verified_at ? ` · ${t('identity verified', 'identitas terverifikasi')}` : ''}</p>
    <p className="rounded-lg bg-[var(--egvox-bg-subtle)] p-2">{d.description}</p>
    <Notice error={error} notice={notice} />
    {d.erasure_assessment && d.request_type === 'deletion' && <div className="rounded-lg border p-2">
      <p className="font-semibold">{t('Erasure assessment', 'Penilaian penghapusan')}</p>
      {d.erasure_assessment.blocking.map((b) => <p key={b.category} className="text-[#C43D3D]">✕ {b.basis}</p>)}
      {d.erasure_assessment.retained.map((k) => <p key={k.category}>• {t('Retained', 'Disimpan')}: {k.basis}</p>)}
      {!d.erasure_assessment.blocking.length && !d.erasure_assessment.retained.length && <p>{t('No blocking or retained obligations.', 'Tidak ada kewajiban yang memblokir atau wajib disimpan.')}</p>}</div>}
    {!closed && <div className="space-y-2">
      <textarea value={note} onChange={(e) => setNote(e.target.value)} rows={2} className={input} placeholder={t('Note (identity check, status change or rejection reason)', 'Catatan (cek identitas, perubahan status, atau alasan penolakan)')} />
      <div className="flex flex-wrap gap-2">
        <button type="button" disabled={busy} className={secondaryBtn} onClick={() => void act(() => post(`/compliance/dsr/${rid}/assign`, {}), t('Assigned to you.', 'Ditugaskan kepada Anda.'))}>{t('Assign to me', 'Tugaskan ke saya')}</button>
        {!d.identity_verified_at && <button type="button" disabled={busy || note.trim().length < 5} className={secondaryBtn} onClick={() => void act(() => post(`/compliance/dsr/${rid}/verify-identity`, { method: 'document_check', note }), t('Identity verified.', 'Identitas terverifikasi.'))}>{t('Record identity check', 'Catat cek identitas')}</button>}
        {['received', 'identity_verification', 'awaiting_subject'].includes(d.status) && <button type="button" disabled={busy || note.trim().length < 5} className={secondaryBtn} onClick={() => void act(() => post(`/compliance/dsr/${rid}/status`, { status: 'in_progress', note }), t('Processing started.', 'Pemrosesan dimulai.'))}>{t('Start processing', 'Mulai proses')}</button>}
        {d.status === 'in_progress' && <button type="button" disabled={busy || note.trim().length < 5} className={secondaryBtn} onClick={() => void act(() => post(`/compliance/dsr/${rid}/status`, { status: 'awaiting_subject', note }), t('Waiting for the subject.', 'Menunggu subjek.'))}>{t('Ask the subject', 'Minta info subjek')}</button>}
        {!d.extended_due_at && <button type="button" disabled={busy || note.trim().length < 10} className={secondaryBtn} onClick={() => void act(() => post(`/compliance/dsr/${rid}/extend`, { reason: note }), t('Response window extended.', 'Batas waktu diperpanjang.'))}>{t('Extend window', 'Perpanjang batas waktu')}</button>}
        {d.status === 'in_progress' && ['access', 'portability'].includes(d.request_type) && <button type="button" disabled={busy} className={secondaryBtn} onClick={() => void act(() => post(`/compliance/dsr/${rid}/export`, {}), t('Export generated for 7 days.', 'Ekspor dibuat untuk 7 hari.'))}>{t('Generate export', 'Buat ekspor')}</button>}
        {d.status === 'in_progress' && d.request_type === 'deletion' && !d.erasure_applied_at && <button type="button" disabled={busy || Boolean(d.erasure_assessment?.blocking.length)} className={secondaryBtn + ' text-[#C43D3D]'} onClick={() => void act(() => post(`/compliance/dsr/${rid}/erasure`, {}), t('Erasure applied.', 'Penghapusan diterapkan.'))}>{t('Apply erasure', 'Terapkan penghapusan')}</button>}
        <button type="button" disabled={busy || note.trim().length < 5} className={secondaryBtn + ' text-[#C43D3D]'} onClick={() => void act(() => post(`/compliance/dsr/${rid}/status`, { status: 'rejected', note }), t('Request rejected with reasons.', 'Permintaan ditolak dengan alasan.'))}>{t('Reject', 'Tolak')}</button></div>
      {d.status === 'in_progress' && <div className="flex flex-wrap gap-2"><input value={outcome} onChange={(e) => setOutcome(e.target.value)} className={input + ' mt-0 flex-1'} placeholder={t('Outcome summary for the subject', 'Ringkasan hasil untuk subjek')} />
        <button type="button" disabled={busy || outcome.trim().length < 10} className={primaryBtn} onClick={() => void act(() => post(`/compliance/dsr/${rid}/close`, { outcome_summary: outcome }), t('Request closed.', 'Permintaan ditutup.'))}>{t('Close request', 'Tutup permintaan')}</button></div>}
    </div>}
    {d.outcome_summary && <p>{t('Outcome', 'Hasil')}: {d.outcome_summary}</p>}
    {(d.exceptions || []).length > 0 && <p>{t('Retained records', 'Catatan yang disimpan')}: {(d.exceptions || []).map((x) => x.basis).join(' · ')}</p>}
    {(d.events || []).length > 0 && <details><summary className="cursor-pointer font-semibold">{t('History', 'Riwayat')}</summary>{(d.events || []).map((e, i) => <p key={i}>{new Date(e.created_at).toLocaleString(locale)} · {e.action}{e.note ? ` · ${e.note}` : ''}</p>)}</details>}
  </div>;
};

// ------------------------------------------------------------------------------------------------ console
export const ComplianceConsole: React.FC = () => {
  const { t, id, locale } = useT();
  const [overview, setOverview] = useState<{ dsr_by_status: Record<string, number>; dsr_overdue: number; legal_holds_active: number; policies_awaiting_review: number; evidence_awaiting_scan: number } | null>(null);
  const [dsr, setDsr] = useState<Dsr[]>([]); const [open, setOpen] = useState(''); const [policies, setPolicies] = useState<Policy[]>([]);
  const [runs, setRuns] = useState<{ id: string; category: string; evaluated: number; scheduled: number; skipped_hold: number; skipped_protected: number; created_at: string }[]>([]);
  const [holds, setHolds] = useState<{ id: string; subject_type: string; subject_id: string; reason: string; case_reference: string | null; status: string; placed_at: string }[]>([]);
  const [scan, setScan] = useState<{ id: string; original_filename: string; scan_result: string; created_at: string }[]>([]);
  const [edit, setEdit] = useState<Record<string, { days: string; reason: string }>>({}); const [hold, setHold] = useState({ subject_type: 'user', subject_id: '', reason: '', case_reference: '' });
  const [releaseReason, setReleaseReason] = useState(''); const [ext, setExt] = useState({ request_type: 'deletion', jurisdiction: 'ID_PDP', description: '', reference: '' });
  const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const load = useCallback(async () => {
    try { setOverview(await egvoxApi('/compliance/overview')); } catch (e) { setError(errorText(e, t('Unable to load compliance', 'Tidak dapat memuat kepatuhan'))); return; }
    const [q, p, h] = await Promise.all([egvoxApi<{ items: Dsr[] }>('/compliance/dsr'), egvoxApi<{ items: Policy[]; runs: typeof runs }>('/compliance/retention-policies'), egvoxApi<{ items: typeof holds }>('/compliance/legal-holds?status=active')]);
    setDsr(q.items); setPolicies(p.items); setRuns(p.runs); setHolds(h.items);
    setScan((await egvoxApi<{ items: typeof scan }>('/compliance/evidence/awaiting-scan').catch(() => ({ items: [] }))).items);
  }, [t]);
  useEffect(() => { let a = true; void (async () => { if (a) await load(); })(); return () => { a = false; }; }, [load]);
  const act = async (fn: () => Promise<unknown>, ok: string) => { setError(''); setNotice(''); try { await fn(); setNotice(ok); await load(); } catch (e) { setError(errorText(e, t('Action failed', 'Aksi gagal'))); } };
  if (!overview) return <section className={card}><Notice error={error} />{!error && <LoadingBlock />}</section>;
  return <div className="space-y-4">
    <section className="grid gap-3 sm:grid-cols-5">{[[t('Open requests', 'Permintaan terbuka'), Object.entries(overview.dsr_by_status).filter(([k]) => !['fulfilled', 'partially_fulfilled', 'rejected', 'withdrawn'].includes(k)).reduce((a, [, v]) => a + v, 0)],
      [t('Overdue', 'Terlambat'), overview.dsr_overdue], [t('Active legal holds', 'Legal hold aktif'), overview.legal_holds_active], [t('Policies awaiting review', 'Kebijakan menunggu tinjauan'), overview.policies_awaiting_review],
      [t('Evidence awaiting scan', 'Bukti menunggu pindai'), overview.evidence_awaiting_scan]].map(([l, v]) => <div key={String(l)} className={card}><p className="text-xs text-[var(--egvox-text-muted)]">{l}</p><p className="mt-1 text-2xl font-bold tabular-nums">{v}</p></div>)}</section>
    <Notice error={error} notice={notice} />

    <section className={card}><h2 className="font-bold">{t('Data subject requests', 'Permintaan subjek data')}</h2>
      {!dsr.length && <p className="mt-3 rounded-xl border border-dashed p-5 text-center text-sm text-[var(--egvox-text-muted)]">{t('No privacy requests yet.', 'Belum ada permintaan privasi.')}</p>}
      <div className="mt-3 space-y-2">{dsr.map((r) => <div key={r.id}><button type="button" onClick={() => setOpen(open === r.id ? '' : r.id)} className="flex w-full flex-wrap items-center justify-between gap-2 rounded-xl border border-[var(--egvox-border-default)] p-3 text-left text-sm hover:bg-[var(--egvox-bg-subtle)]">
        <span><span className="font-semibold">{r.code} · {(id ? TYPES[r.request_type]?.[1] : TYPES[r.request_type]?.[0]) || r.request_type}</span><span className="block text-xs text-[var(--egvox-text-muted)]">{r.subject_name || r.external_subject_reference} · {r.jurisdiction} · {t('due', 'tenggat')} {new Date(r.extended_due_at || r.due_at).toLocaleDateString(locale)}{r.overdue ? ` · ${t('overdue', 'terlambat')}` : ''}</span></span>
        <StatusPill value={r.status} /></button>{open === r.id && <DsrDetail id={r.id} onChanged={() => void load()} />}</div>)}</div>
      <details className="mt-3 text-xs"><summary className="cursor-pointer font-semibold">{t('Record a request received outside the platform (e.g. a bystander)', 'Catat permintaan dari luar platform (mis. orang sekitar)')}</summary>
        <div className="mt-2 grid gap-2 sm:grid-cols-3"><select value={ext.request_type} onChange={(e) => setExt({ ...ext, request_type: e.target.value })} className={input + ' mt-0'}>{Object.entries(TYPES).map(([k, v]) => <option key={k} value={k}>{id ? v[1] : v[0]}</option>)}</select>
          <select value={ext.jurisdiction} onChange={(e) => setExt({ ...ext, jurisdiction: e.target.value })} className={input + ' mt-0'}>{['ID_PDP', 'GDPR', 'OTHER'].map((j) => <option key={j} value={j}>{j}</option>)}</select>
          <input value={ext.reference} onChange={(e) => setExt({ ...ext, reference: e.target.value })} className={input + ' mt-0'} placeholder={t('Subject reference (ticket, no extra personal data)', 'Referensi subjek (tiket, tanpa data pribadi tambahan)')} />
          <textarea value={ext.description} onChange={(e) => setExt({ ...ext, description: e.target.value })} rows={2} className={input + ' mt-0 sm:col-span-3'} placeholder={t('What is requested and which footage or records it concerns', 'Apa yang diminta dan rekaman atau catatan mana yang terkait')} />
          <button type="button" disabled={ext.description.trim().length < 10 || ext.reference.trim().length < 3} className={primaryBtn + ' sm:col-span-3'} onClick={() => void act(() => post('/compliance/dsr', { request_type: ext.request_type, jurisdiction: ext.jurisdiction, description: ext.description, external_subject_reference: ext.reference }), t('Request recorded.', 'Permintaan dicatat.'))}>{t('Record request', 'Catat permintaan')}</button></div></details></section>

    <section className={card}><h2 className="font-bold">{t('Retention policies', 'Kebijakan retensi')}</h2>
      <p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{t('Configuration awaiting owner/legal review — not legal advice. Changes are versioned, never below the statutory minimum, and need re-approval.', 'Konfigurasi menunggu tinjauan pemilik/hukum — bukan nasihat hukum. Perubahan diberi versi, tidak pernah di bawah minimum wajib, dan perlu disetujui ulang.')}</p>
      <div className="mt-3 space-y-2 text-xs">{policies.map((p) => { const e = edit[p.category] || { days: String(p.retention_days), reason: '' };
        return <div key={p.category} className="rounded-lg border border-[var(--egvox-border-default)] p-2">
          <div className="flex flex-wrap items-center justify-between gap-2"><span className="font-semibold">{(id ? CATEGORY[p.category]?.[1] : CATEGORY[p.category]?.[0]) || p.category} · {p.retention_days} {t('days', 'hari')} · {p.action === 'purge' ? t('purge', 'musnahkan') : t('retain', 'simpan')}{p.automated ? ` · ${t('automated', 'otomatis')}` : ''} · v{p.version}</span><StatusPill value={p.review_status} /></div>
          <p className="text-[var(--egvox-text-muted)]">{p.description} · {t('minimum', 'minimum')} {p.minimum_days} · {p.legal_basis}</p>
          <div className="mt-1 flex flex-wrap items-center gap-2"><input value={e.days} onChange={(ev) => setEdit({ ...edit, [p.category]: { ...e, days: ev.target.value } })} inputMode="numeric" className={input + ' mt-0 w-24'} />
            <input value={e.reason} onChange={(ev) => setEdit({ ...edit, [p.category]: { ...e, reason: ev.target.value } })} className={input + ' mt-0 flex-1'} placeholder={t('Reason for change', 'Alasan perubahan')} />
            <button type="button" disabled={!Number(e.days) || e.reason.trim().length < 5} className={secondaryBtn} onClick={() => void act(() => egvoxApi(`/compliance/retention-policies/${p.category}`, { method: 'PUT', body: JSON.stringify({ retention_days: Number(e.days), action: p.action, legal_basis: p.legal_basis, automated: p.automated, reason: e.reason }) }), t('Policy changed; awaiting approval.', 'Kebijakan diubah; menunggu persetujuan.'))}>{t('Save', 'Simpan')}</button>
            {p.review_status !== 'approved' && <button type="button" className={secondaryBtn} onClick={() => void act(() => post(`/compliance/retention-policies/${p.category}/approve`, { reason: 'Approved by owner' }), t('Approval recorded.', 'Persetujuan dicatat.'))}>{t('Record owner approval', 'Catat persetujuan pemilik')}</button>}
            {p.action === 'purge' && p.automated && <button type="button" className={secondaryBtn} onClick={() => void act(() => post(`/compliance/retention-runs?category=${p.category}`, {}), t('Retention sweep completed.', 'Sweep retensi selesai.'))}>{t('Run sweep', 'Jalankan sweep')}</button>}</div></div>; })}</div>
      {runs.length > 0 && <details className="mt-3 text-xs"><summary className="cursor-pointer font-semibold">{t('Recent sweeps', 'Sweep terakhir')}</summary>{runs.map((r) => <p key={r.id}>{new Date(r.created_at).toLocaleString(locale)} · {r.category} · {t('evaluated', 'dievaluasi')} {r.evaluated} · {t('scheduled', 'dijadwalkan')} {r.scheduled} · {t('held', 'ditahan')} {r.skipped_hold} · {t('protected', 'dilindungi')} {r.skipped_protected}</p>)}</details>}</section>

    <section className={card}><h2 className="font-bold">{t('Legal holds', 'Legal hold')}</h2>
      <div className="mt-2 space-y-1 text-xs">{!holds.length && <p className="text-[var(--egvox-text-muted)]">{t('No active legal holds.', 'Tidak ada legal hold aktif.')}</p>}
        {holds.map((h) => <div key={h.id} className="flex flex-wrap items-center justify-between gap-2 rounded-lg border border-[var(--egvox-border-default)] p-2"><span>{statusLabel(h.subject_type, locale)} {h.subject_id.slice(0, 8)} · {h.case_reference || '—'} · {h.reason}</span>
          <button type="button" disabled={releaseReason.trim().length < 10} className={secondaryBtn} onClick={() => void act(() => post(`/compliance/legal-holds/${h.id}/release`, { reason: releaseReason }), t('Hold released.', 'Legal hold dilepas.'))}>{t('Release', 'Lepas')}</button></div>)}
        {holds.length > 0 && <input value={releaseReason} onChange={(e) => setReleaseReason(e.target.value)} className={input} placeholder={t('Reason to release', 'Alasan melepas')} />}</div>
      <div className="mt-3 grid gap-2 text-xs sm:grid-cols-4"><select value={hold.subject_type} onChange={(e) => setHold({ ...hold, subject_type: e.target.value })} className={input + ' mt-0'}>{['user', 'organization', 'work_order', 'media_file', 'dispute', 'official_project'].map((s) => <option key={s} value={s}>{statusLabel(s, locale)}</option>)}</select>
        <input value={hold.subject_id} onChange={(e) => setHold({ ...hold, subject_id: e.target.value.trim() })} className={input + ' mt-0'} placeholder={t('Subject ID', 'ID subjek')} />
        <input value={hold.case_reference} onChange={(e) => setHold({ ...hold, case_reference: e.target.value })} className={input + ' mt-0'} placeholder={t('Case reference', 'Referensi kasus')} />
        <input value={hold.reason} onChange={(e) => setHold({ ...hold, reason: e.target.value })} className={input + ' mt-0'} placeholder={t('Reason', 'Alasan')} />
        <button type="button" disabled={!/^[0-9a-f-]{36}$/.test(hold.subject_id) || hold.reason.trim().length < 10} className={primaryBtn + ' sm:col-span-4'} onClick={() => void act(() => post('/compliance/legal-holds', { ...hold, case_reference: hold.case_reference || null }), t('Legal hold placed.', 'Legal hold dipasang.'))}>{t('Place legal hold', 'Pasang legal hold')}</button></div></section>

    {scan.length > 0 && <section className={card}><h2 className="font-bold">{t('Evidence awaiting malware scan', 'Bukti menunggu pemindaian malware')}</h2>
      <div className="mt-2 space-y-1 text-xs">{scan.map((s) => <div key={s.id} className="flex flex-wrap items-center justify-between gap-2"><span>{s.original_filename} · {statusLabel(s.scan_result, locale)}</span>
        <button type="button" className={secondaryBtn} onClick={() => void act(() => post(`/compliance/evidence/${s.id}/rescan`, {}), t('Rescanned.', 'Dipindai ulang.'))}>{t('Rescan', 'Pindai ulang')}</button></div>)}</div></section>}
  </div>;
};

// ------------------------------------------------------------------------------------------------ self-service
export const PrivacyCenter: React.FC = () => {
  const { t, id, locale } = useT();
  const [items, setItems] = useState<(Dsr & { export_id: string | null })[] | null>(null); const [notice, setNoticeText] = useState('');
  const [form, setForm] = useState({ request_type: 'access', jurisdiction: 'ID_PDP', description: '' }); const [error, setError] = useState(''); const [ok, setOk] = useState('');
  const load = useCallback(async () => { try { const r = await egvoxApi<{ items: (Dsr & { export_id: string | null })[]; notice: string }>('/privacy/requests'); setItems(r.items); setNoticeText(r.notice); } catch (e) { setError(errorText(e, t('Unable to load privacy requests', 'Tidak dapat memuat permintaan privasi'))); setItems([]); } }, [t]);
  useEffect(() => { let a = true; void (async () => { if (a) await load(); })(); return () => { a = false; }; }, [load]);
  const act = async (fn: () => Promise<unknown>, msg: string) => { setError(''); setOk(''); try { await fn(); setOk(msg); await load(); } catch (e) { setError(errorText(e, t('Action failed', 'Aksi gagal'))); } };
  const download = async (rid: string, code: string) => { try { const res = await fetch(`/api/v1/privacy/requests/${rid}/export`, { credentials: 'same-origin' }); if (!res.ok) throw new Error(t('Export is not available', 'Ekspor tidak tersedia'));
    const url = URL.createObjectURL(await res.blob()); const a = document.createElement('a'); a.href = url; a.download = `${code}-personal-data.json`; a.click(); URL.revokeObjectURL(url); } catch (e) { setError(errorText(e, t('Download failed', 'Unduhan gagal'))); } };
  if (!items) return <LoadingBlock />;
  return <section className={card}><h2 className="font-bold">{t('Privacy & my data', 'Privasi & data saya')}</h2>
    <p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{notice}</p>
    <Notice error={error} notice={ok} />
    <div className="mt-3 grid gap-2 text-sm sm:grid-cols-2"><select value={form.request_type} onChange={(e) => setForm({ ...form, request_type: e.target.value })} className={input + ' mt-0'}>{Object.entries(TYPES).map(([k, v]) => <option key={k} value={k}>{id ? v[1] : v[0]}</option>)}</select>
      <select value={form.jurisdiction} onChange={(e) => setForm({ ...form, jurisdiction: e.target.value })} className={input + ' mt-0'}><option value="ID_PDP">{t('Indonesia (PDP Law)', 'Indonesia (UU PDP)')}</option><option value="GDPR">{t('EU/EEA (GDPR)', 'UE/EEA (GDPR)')}</option><option value="OTHER">{t('Other', 'Lainnya')}</option></select>
      <textarea value={form.description} onChange={(e) => setForm({ ...form, description: e.target.value })} rows={2} className={input + ' mt-0 sm:col-span-2'} placeholder={t('Describe your request', 'Jelaskan permintaan Anda')} />
      <button type="button" disabled={form.description.trim().length < 10} className={primaryBtn + ' sm:col-span-2'} onClick={() => void act(() => post('/privacy/requests', form), t('Request submitted.', 'Permintaan dikirim.'))}>{t('Submit privacy request', 'Kirim permintaan privasi')}</button></div>
    <div className="mt-3 space-y-2 text-xs">{items.map((r) => <div key={r.id} className="rounded-lg border border-[var(--egvox-border-default)] p-2">
      <div className="flex flex-wrap items-center justify-between gap-2"><span className="font-semibold">{r.code} · {(id ? TYPES[r.request_type]?.[1] : TYPES[r.request_type]?.[0]) || r.request_type}</span><StatusPill value={r.status} /></div>
      <p className="text-[var(--egvox-text-muted)]">{t('Response due', 'Respons paling lambat')} {new Date(r.extended_due_at || r.due_at).toLocaleString(locale)}</p>
      {r.outcome_summary && <p>{r.outcome_summary}</p>}
      {(r.exceptions || []).length > 0 && <p>{t('Kept by law or licence', 'Disimpan karena hukum atau lisensi')}: {(r.exceptions || []).map((x) => x.basis).join(' · ')}</p>}
      <div className="mt-1 flex gap-2">{r.export_id && <button type="button" className={secondaryBtn} onClick={() => void download(r.id, r.code)}>{t('Download my data', 'Unduh data saya')}</button>}
        {['received', 'identity_verification', 'awaiting_subject'].includes(r.status) && <button type="button" className={secondaryBtn} onClick={() => void act(() => post(`/privacy/requests/${r.id}/withdraw`, {}), t('Request withdrawn.', 'Permintaan ditarik.'))}>{t('Withdraw', 'Tarik')}</button>}</div></div>)}</div>
  </section>;
};
