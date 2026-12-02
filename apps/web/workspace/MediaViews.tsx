'use client';
// Phase 09 — Private media submission and storage (Master PRD §7). Uploads go straight from the browser to the
// private Supabase Storage bucket over resumable TUS with a short-lived, single-object token issued by FastAPI. The
// registry, status and access decisions are all FastAPI data; no object key or storage credential reaches the browser.
import React, { useCallback, useEffect, useRef, useState } from 'react';
import Link from 'next/link';
import { egvoxApi } from '@/lib/egvox-api';
import { useAppState } from '@/lib/hooks/useAppState';
import { sha256File, tusUpload, type UploadContract } from '@/lib/media-upload';
import { card, idempotencyKey, input, LoadingBlock, Notice, primaryBtn, secondaryBtn, StatusPill } from './recruitment-ui';
import { statusLabel } from '@/packages/i18n/status-labels';

type Version = { id: string; media_file_id: string; version: number; original_filename: string; size_bytes: number; sha256: string | null; mime_type: string | null;
  video_codec: string | null; duration_ms: number | null; width: number | null; height: number | null; status: string; status_reason: string | null; scan_result: string;
  uploaded_at: string; validated_at: string | null; retention_until: string | null };
type MediaFile = { id: string; title: string; current_version: number; created_at: string; versions: Version[] };
type OpenSession = { id: string; status: string; original_filename: string; declared_size_bytes: number; expires_at: string; failure_reason: string | null };
type Registry = { viewer_role: 'freelancer' | 'organization'; items: MediaFile[]; open_sessions: OpenSession[]; storage_configured: boolean; scanner_configured: boolean };

const errorText = (e: unknown, fallback: string) => (e instanceof Error ? e.message : fallback);
const ACCEPT: Record<string, string> = { mp4: 'video/mp4', mov: 'video/quicktime', mkv: 'video/x-matroska', webm: 'video/webm' };
export const formatBytes = (n: number) => n >= 1e9 ? (n / 1e9).toFixed(2) + ' GB' : n >= 1e6 ? (n / 1e6).toFixed(1) + ' MB' : Math.max(1, Math.round(n / 1e3)) + ' KB';
const duration = (ms: number | null) => (ms === null ? '—' : `${Math.floor(ms / 60000)}:${String(Math.floor((ms % 60000) / 1000)).padStart(2, '0')}`);

const STATUS_HELP: Record<string, [string, string]> = {
  quarantined: ['Quarantined — waiting for technical validation and malware scan.', 'Karantina — menunggu validasi teknis dan pemindaian malware.'],
  technical_validation: ['Technical validation in progress.', 'Validasi teknis sedang berjalan.'],
  human_review: ['Passed technical checks — waiting for QA review.', 'Lolos pemeriksaan teknis — menunggu review QA.'],
  rejected: ['Rejected by technical validation.', 'Ditolak oleh validasi teknis.'],
  accepted: ['Accepted.', 'Diterima.'],
};

async function openDownload(versionId: string, purpose: string, reason?: string) {
  const r = await egvoxApi<{ url: string }>('/media/versions/' + versionId + '/download-url', { method: 'POST', body: JSON.stringify({ purpose, ...(reason ? { reason } : {}) }) });
  window.open(r.url, '_blank', 'noopener,noreferrer');
}

export const WorkOrderMediaSection: React.FC<{ workOrderId: string; workOrderStatus: string }> = ({ workOrderId, workOrderStatus }) => {
  const { locale } = useAppState(); const id = locale === 'id';
  const [data, setData] = useState<Registry | null>(null); const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const [file, setFile] = useState<File | null>(null); const [replaceFor, setReplaceFor] = useState('');
  const [phase, setPhase] = useState<'' | 'hashing' | 'uploading' | 'finalizing'>(''); const [progress, setProgress] = useState(0);
  const abort = useRef<AbortController | null>(null);
  const load = useCallback(async () => egvoxApi<Registry>('/work-orders/' + workOrderId + '/media'), [workOrderId]);
  useEffect(() => { let active = true; void load().then((r) => { if (active) setData(r); }).catch((e) => { if (active) setError(errorText(e, (id?'Tidak dapat memuat media':'Unable to load media'))); }); return () => { active = false; }; }, [id, load]);
  const funded = ['funding_confirmed', 'active'].includes(workOrderStatus);

  const upload = async (e: React.FormEvent) => {
    e.preventDefault(); if (!file) return; setError(''); setNotice('');
    const ext = file.name.split('.').pop()?.toLowerCase() || ''; const mime = ACCEPT[ext];
    if (!mime) { setError(id ? 'Format harus MP4, MOV, MKV atau WebM.' : 'Use MP4, MOV, MKV or WebM.'); return; }
    abort.current = new AbortController();
    try {
      setPhase('hashing'); setProgress(0);
      const sha256 = await sha256File(file, (d) => setProgress(d / file.size));
      const session = await egvoxApi<{ id: string; upload: UploadContract }>('/work-orders/' + workOrderId + '/media/upload-sessions', { method: 'POST',
        headers: { 'Idempotency-Key': idempotencyKey() }, body: JSON.stringify({ filename: file.name, mime_type: mime, size_bytes: file.size, sha256, ...(replaceFor ? { media_file_id: replaceFor } : {}) }) });
      setPhase('uploading'); setProgress(0);
      await tusUpload(file, session.id, session.upload, (sent) => setProgress(sent / file.size), abort.current.signal);
      setPhase('finalizing');
      await egvoxApi('/media/upload-sessions/' + session.id + '/complete', { method: 'POST', body: '{}' });
      setNotice(id ? 'File diterima dan masuk karantina untuk validasi teknis.' : 'File received and placed in quarantine for technical validation.');
      setFile(null); setReplaceFor(''); setData(await load());
    } catch (err) { setError(errorText(err, (id?'Unggah gagal':'Upload failed'))); } finally { setPhase(''); abort.current = null; }
  };
  const cancelSession = async (sid: string) => { try { await egvoxApi('/media/upload-sessions/' + sid + '/cancel', { method: 'POST', body: '{}' }); setData(await load()); } catch (e) { setError(errorText(e, (id?'Pembatalan gagal':'Cancel failed'))); } };
  const download = async (v: Version, purpose: string) => { setError(''); try { await openDownload(v.id, purpose); } catch (e) { setError(errorText(e, (id?'Unduhan tidak diizinkan':'Download not permitted'))); } };

  if (!data) return <section className={card}><h2 className="font-bold">{id ? 'Media privat' : 'Private media'}</h2>{error ? <Notice error={error} /> : <LoadingBlock />}</section>;
  const freelancer = data.viewer_role === 'freelancer';
  return <section className={card + ' space-y-4'}>
    <div><h2 className="font-bold">{id ? 'Media privat' : 'Private media'}</h2>
      <p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{id ? 'Video mentah tidak pernah publik. Setiap file disimpan privat, diverifikasi SHA-256, dipindai malware, lalu menunggu review QA. Upload tidak mengalihkan kepemilikan atau hak.' : 'Raw video is never public. Each file is stored privately, verified with SHA-256, scanned for malware, then waits for QA review. Uploading does not transfer ownership or rights.'}</p></div>
    <Notice error={error} notice={notice} />
    {!data.storage_configured && <p className="rounded-lg bg-amber-50 p-2 text-xs text-amber-900">{id ? 'Penyimpanan media privat belum dikonfigurasi; upload tidak tersedia.' : 'Private media storage is not configured yet; uploads are unavailable.'}</p>}
    {data.storage_configured && !data.scanner_configured && <p className="rounded-lg bg-amber-50 p-2 text-xs text-amber-900">{id ? 'Pemindai malware belum aktif: file tetap di karantina sampai pemindaian tersedia.' : 'Malware scanner is not active: files stay in quarantine until scanning is available.'}</p>}
    {freelancer && (funded ? <form onSubmit={upload} className="grid gap-3 sm:grid-cols-[1fr_auto] sm:items-end">
      <label className="text-xs font-semibold">{replaceFor ? (id ? 'Versi pengganti (masuk QA ulang)' : 'Replacement version (re-enters QA)') : (id ? 'File video (MP4, MOV, MKV, WebM)' : 'Video file (MP4, MOV, MKV, WebM)')}
        <input type="file" accept=".mp4,.mov,.mkv,.webm,video/mp4,video/quicktime,video/x-matroska,video/webm" disabled={Boolean(phase) || !data.storage_configured} onChange={(e) => setFile(e.target.files?.[0] || null)} className={input} /></label>
      <div className="flex gap-2">{phase ? <button type="button" className={secondaryBtn} onClick={() => abort.current?.abort()}>{id ? 'Jeda' : 'Pause'}</button> : null}
        <button disabled={!file || Boolean(phase) || !data.storage_configured} className={primaryBtn}>{id ? 'Upload' : 'Upload'}</button></div>
      {phase && <div className="sm:col-span-2"><div className="h-2 overflow-hidden rounded bg-[var(--egvox-bg-subtle)]"><div className="h-2 bg-[#027F86] transition-all" style={{ width: `${Math.round(progress * 100)}%` }} /></div>
        <p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{phase === 'hashing' ? (id ? 'Menghitung checksum SHA-256…' : 'Computing SHA-256 checksum…') : phase === 'uploading' ? (id ? 'Mengunggah (dapat dilanjutkan bila terputus)…' : 'Uploading (resumable if interrupted)…') : (id ? 'Mendaftarkan file…' : 'Registering file…')} {Math.round(progress * 100)}%</p></div>}
      {replaceFor && !phase && <button type="button" className="text-left text-xs text-[#027F86]" onClick={() => setReplaceFor('')}>{id ? 'Batal mengganti' : 'Cancel replacement'}</button>}
    </form> : <p className="text-xs text-[var(--egvox-text-muted)]">{id ? 'Upload dibuka setelah pendanaan Work Order dikonfirmasi.' : 'Uploads open once the Work Order funding is confirmed.'}</p>)}
    {freelancer && data.open_sessions.length > 0 && <div><h3 className="text-sm font-semibold">{id ? 'Sesi upload terbuka' : 'Open upload sessions'}</h3>
      {data.open_sessions.map((s) => <div key={s.id} className="mt-1 flex flex-wrap items-center justify-between gap-2 text-xs"><span>{s.original_filename} · {formatBytes(s.declared_size_bytes)} · {s.failure_reason || (id ? 'kedaluwarsa ' : 'expires ') + new Date(s.expires_at).toLocaleTimeString()}</span>
        <span className="flex items-center gap-2"><StatusPill value={s.status} />{s.status !== 'failed' && <button type="button" className={secondaryBtn} onClick={() => void cancelSession(s.id)}>{id ? 'Batalkan' : 'Cancel'}</button>}</span></div>)}</div>}
    <div className="divide-y divide-[var(--egvox-border-default)]">{data.items.map((f) => <div key={f.id} className="py-3">
      <div className="flex flex-wrap items-center justify-between gap-2"><p className="text-sm font-semibold">{f.title}</p>{freelancer && funded && <button type="button" className={secondaryBtn} onClick={() => setReplaceFor(f.id)}>{id ? 'Unggah versi baru' : 'Upload new version'}</button>}</div>
      {f.versions.map((v) => <div key={v.id} className="mt-2 rounded-xl bg-[var(--egvox-bg-canvas)] p-3 text-xs">
        <div className="flex flex-wrap items-center justify-between gap-2"><span className="font-semibold">v{v.version} · {formatBytes(v.size_bytes)} · {duration(v.duration_ms)}{v.width ? ` · ${v.width}×${v.height}` : ''}{v.video_codec ? ' · ' + v.video_codec : ''}</span><StatusPill value={v.status} /></div>
        <p className="mt-1 text-[var(--egvox-text-muted)]">{(STATUS_HELP[v.status]?.[id ? 1 : 0]) || ''}{v.status_reason && v.status !== 'quarantined' ? ' · ' + v.status_reason.replaceAll('_', ' ') : ''}</p>
        {v.sha256 && <p className="mt-1 break-all font-mono text-[10px] text-[var(--egvox-text-muted)]">SHA-256 {v.sha256}</p>}
        {!['deleted', 'expired'].includes(v.status) && <button type="button" className="mt-2 text-xs font-semibold text-[#027F86]" onClick={() => void download(v, freelancer ? 'owner_review' : 'vendor_review')}>{id ? 'Unduh (tautan privat sementara)' : 'Download (temporary private link)'}</button>}
      </div>)}
    </div>)}</div>
    {!data.items.length && <p className="text-sm text-[var(--egvox-text-secondary)]">{id ? 'Belum ada file pada Work Order ini.' : 'No files on this Work Order yet.'}</p>}
  </section>;
};

type WorkOrderRow = { id: string; code: string; status: string; project_title: string; vendor_name: string };
export const FreelancerUploadsView: React.FC = () => {
  const { locale } = useAppState(); const id = locale === 'id';
  const [items, setItems] = useState<WorkOrderRow[] | null>(null); const [error, setError] = useState('');
  useEffect(() => { let active = true; void egvoxApi<{ items: WorkOrderRow[] }>('/work-orders').then((r) => { if (active) setItems(r.items || []); }).catch((e) => { if (active) setError(errorText(e, (id?'Tidak dapat memuat Work Order':'Unable to load Work Orders'))); }); return () => { active = false; }; }, [id]);
  const funded = (items || []).filter((w) => ['funding_confirmed', 'active'].includes(w.status));
  return <section className={card}><h2 className="font-bold">{id ? 'Upload privat' : 'Private uploads'}</h2>
    <p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{id ? 'Upload video hanya untuk Work Order yang sudah didanai.' : 'Upload video only for funded Work Orders.'}</p>
    <Notice error={error} />{items === null && !error ? <LoadingBlock /> : <div className="mt-3 divide-y divide-[var(--egvox-border-default)]">{funded.map((w) =>
      <Link key={w.id} href={'/work-orders/' + w.id + '#media'} className="flex flex-wrap items-center justify-between gap-2 py-3 text-sm"><span><span className="font-semibold">{w.code}</span><span className="block text-xs text-[var(--egvox-text-muted)]">{w.project_title} · {w.vendor_name}</span></span><span className="text-xs font-semibold text-[#027F86]">{id ? 'Kelola media →' : 'Manage media →'}</span></Link>)}
      {items && !funded.length && <p className="py-3 text-sm text-[var(--egvox-text-secondary)]">{id ? 'Belum ada Work Order yang didanai.' : 'No funded Work Orders yet.'}</p>}</div>}
  </section>;
};

type QueueItem = Version & { work_order_id: string; work_order_code: string | null };
type Queue = { items: QueueItem[]; counts: Record<string, number>; scanner_configured: boolean; storage_configured: boolean };
type AccessLog = { events: { action: string; purpose: string | null; actor_user_id: string | null; created_at: string }[]; grants: { id: string; grantee_user_id: string; purpose: string; reason: string; expires_at: string; revoked_at: string | null }[] };
type QueueStatus = 'human_review' | 'quarantined' | 'technical_validation' | 'rejected' | 'all';
export const AdminMediaQueueView: React.FC<{ initialStatus?: QueueStatus }> = ({ initialStatus = 'human_review' }) => {
  const { locale } = useAppState(); const id = locale === 'id';
  const [status, setStatus] = useState<QueueStatus>(initialStatus);
  const [queue, setQueue] = useState<Queue | null>(null); const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const [selected, setSelected] = useState<QueueItem | null>(null); const [log, setLog] = useState<AccessLog | null>(null);
  const [reason, setReason] = useState(''); const [grant, setGrant] = useState({ grantee_user_id: '', purpose: 'vendor_review', reason: '', expires_in_hours: '24' });
  const load = useCallback(async (s: string) => egvoxApi<Queue>('/admin/media/queue?status=' + s), []);
  useEffect(() => { let active = true; void load(status).then((r) => { if (active) { setQueue(r); setError(''); } }).catch((e) => { if (active) setError(errorText(e, (id?'Tidak dapat memuat antrean':'Unable to load queue'))); }); return () => { active = false; }; }, [id, status, load]);
  const select = async (item: QueueItem) => { setSelected(item); setLog(null); try { setLog(await egvoxApi<AccessLog>('/admin/media/versions/' + item.id + '/access-log')); } catch (e) { setError(errorText(e, (id?'Tidak dapat memuat log akses':'Unable to load access log'))); } };
  const act = async (fn: () => Promise<unknown>, ok: string) => { setError(''); setNotice(''); try { await fn(); setNotice(ok); setQueue(await load(status)); if (selected) await select(selected); } catch (e) { setError(errorText(e, (id?'Aksi gagal':'Action failed'))); } };
  return <div className="space-y-5">
    <section className={card}><h1 className="text-xl font-bold">{id?'Media privat — karantina & antrean QA':'Private media — quarantine & QA queue'}</h1>
      <p className="mt-2 text-sm text-[var(--egvox-text-secondary)]">{id?'Hasil validasi teknis, akses QA teraudit, pemberian akses, dan retensi. Keputusan terima/rework/tolak dicatat pada batch review di Data QA & Acceptance.':'Technical validation results, audited QA access, access grants and retention. Accept/rework/reject decisions are recorded on review batches in Data QA & Acceptance.'}</p>
      {queue && <p className="mt-2 text-xs">{id ? 'Penyimpanan terkonfigurasi' : 'Storage configured'}: <strong>{queue.storage_configured ? (id ? 'ya' : 'yes') : (id ? 'tidak' : 'no')}</strong> · {id ? 'Pemindai malware' : 'Malware scanner'}: <strong>{queue.scanner_configured ? (id ? 'aktif' : 'active') : (id ? 'belum dikonfigurasi (fail closed)' : 'not configured (fail closed)')}</strong> · {Object.entries(queue.counts).map(([k, v]) => `${statusLabel(k, locale)} ${v}`).join(' · ') || (id ? 'belum ada media' : 'no media')}</p>}
      <div className="mt-3 flex flex-wrap gap-2">{(['human_review', 'quarantined', 'technical_validation', 'rejected', 'all'] as const).map((s) => <button key={s} type="button" onClick={() => { if (s !== status) { setQueue(null); setSelected(null); setStatus(s); } }} className={status === s ? primaryBtn : secondaryBtn}>{statusLabel(s, locale)}</button>)}</div></section>
    <Notice error={error} notice={notice} />
    {!queue ? <LoadingBlock /> : <section className={card}><div className="divide-y divide-[var(--egvox-border-default)]">{queue.items.map((i) =>
      <button key={i.id} type="button" onClick={() => void select(i)} className="flex w-full flex-wrap items-center justify-between gap-2 py-2 text-left text-sm"><span><span className="font-semibold">{i.work_order_code || i.work_order_id.slice(0, 8)}</span> · {i.original_filename} v{i.version}<span className="block text-xs text-[var(--egvox-text-muted)]">{formatBytes(i.size_bytes)} · scan {i.scan_result}{i.status_reason ? ' · ' + i.status_reason : ''}</span></span><StatusPill value={i.status} /></button>)}</div>
      {!queue.items.length && <p className="text-sm text-[var(--egvox-text-muted)]">{id?'Tidak ada media dalam status ini.':'No media in this state.'}</p>}</section>}
    {selected && <section className={card + ' space-y-4'}><h2 className="font-bold">{selected.original_filename} · v{selected.version}</h2>
      <div className="grid gap-3 sm:grid-cols-[1fr_auto] sm:items-end"><label className="text-xs font-semibold">{id?'Alasan akses QA (dicatat)':'QA access reason (logged)'}<input value={reason} onChange={(e) => setReason(e.target.value)} className={input} /></label>
        <button type="button" disabled={reason.trim().length < 5} className={primaryBtn} onClick={() => void act(() => openDownload(selected.id, 'qa_review', reason), (id?'Tautan QA sementara dibuka dan dicatat.':'Temporary QA link opened and logged.'))}>{id?'Buka untuk review QA':'Open for QA review'}</button></div>
      {selected.status === 'quarantined' && <button type="button" className={secondaryBtn} onClick={() => void act(() => egvoxApi('/admin/media/versions/' + selected.id + '/revalidate', { method: 'POST', body: '{}' }), (id?'Validasi dijadwalkan ulang.':'Validation requeued.'))}>{id?'Jalankan ulang validasi teknis':'Re-run technical validation'}</button>}
      <form className="grid gap-3 md:grid-cols-4" onSubmit={(e) => { e.preventDefault(); void act(() => egvoxApi('/admin/media/versions/' + selected.id + '/grants', { method: 'POST', body: JSON.stringify({ ...grant, expires_in_hours: Number(grant.expires_in_hours) }) }), (id?'Akses diberikan.':'Access grant created.')); }}>
        <label className="text-xs font-semibold md:col-span-2">{id?'ID pengguna penerima':'Grantee user ID'}<input required pattern="[0-9a-f-]{36}" value={grant.grantee_user_id} onChange={(e) => setGrant({ ...grant, grantee_user_id: e.target.value })} className={input} /></label>
        <label className="text-xs font-semibold">{id?'Tujuan':'Purpose'}<select value={grant.purpose} onChange={(e) => setGrant({ ...grant, purpose: e.target.value })} className={input}>{['vendor_review', 'qa_review', 'delivery', 'break_glass'].map((p) => <option key={p}>{p}</option>)}</select></label>
        <label className="text-xs font-semibold">{id?'Jam (≤720)':'Hours (≤720)'}<input type="number" min={1} max={720} value={grant.expires_in_hours} onChange={(e) => setGrant({ ...grant, expires_in_hours: e.target.value })} className={input} /></label>
        <label className="text-xs font-semibold md:col-span-3">{id?'Alasan':'Reason'}<input required minLength={5} value={grant.reason} onChange={(e) => setGrant({ ...grant, reason: e.target.value })} className={input} /></label>
        <div className="flex items-end"><button className={primaryBtn}>{id?'Berikan akses (MFA)':'Grant access (MFA)'}</button></div></form>
      {log ? <div className="grid gap-4 md:grid-cols-2"><div><h3 className="text-sm font-semibold">{id?'Akses yang diberikan':'Grants'}</h3>{log.grants.map((g) => <div key={g.id} className="mt-1 flex items-center justify-between gap-2 text-xs"><span>{g.purpose} · {g.grantee_user_id.slice(0, 8)} · {g.revoked_at ? 'revoked' : 'until ' + new Date(g.expires_at).toLocaleString()}</span>{!g.revoked_at && <button type="button" className={secondaryBtn} onClick={() => void act(() => egvoxApi('/admin/media/grants/' + g.id + '/revoke', { method: 'POST', body: '{}' }), (id?'Akses dicabut.':'Grant revoked.'))}>{id?'Cabut':'Revoke'}</button>}</div>)}{!log.grants.length && <p className="text-xs text-[var(--egvox-text-muted)]">{id?'Belum ada akses.':'No grants.'}</p>}</div>
        <div><h3 className="text-sm font-semibold">{id?'Log akses':'Access log'}</h3>{log.events.map((ev, n) => <p key={n} className="text-xs">{new Date(ev.created_at).toLocaleString()} · {statusLabel(ev.action, locale)}{ev.purpose ? ' · ' + ev.purpose : ''}</p>)}</div></div> : <LoadingBlock />}
    </section>}
  </div>;
};
