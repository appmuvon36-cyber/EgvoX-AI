'use client';
// Capture C5 — processing monitor (FR-C-96): the media queue, its failures, and an audited requeue.
import React, { useCallback, useEffect, useRef, useState } from 'react';
import { JOB_STATUSES, jobStatusLabel, jobTypeLabel, type JobStatus, type ProcessingJob } from '@/lib/capture-admin';
import { egvoxApi } from '@/lib/egvox-api';
import { ActionNotice, ConfirmDialog, Labelled, muted, send, useCaptureAction, useT, when } from './capture-admin-ui';
import { card, input, LoadingBlock, secondaryBtn } from './recruitment-ui';

type Page = { items: ProcessingJob[]; next_cursor: string | null; counts: Record<JobStatus, number> };
const page = (status: string, cursor = '') => egvoxApi<Page>(`/admin/capture/processing?${new URLSearchParams({ limit: '20', ...(status ? { status } : {}), ...(cursor ? { cursor } : {}) })}`);

export const CaptureProcessingView: React.FC = () => {
  const { t, locale } = useT(); const action = useCaptureAction(); const dialog = useCaptureAction(); const { fail, clear } = action; const { clear: clearDialog } = dialog;
  const [status, setStatus] = useState<'' | JobStatus>('dead_letter'); const [items, setItems] = useState<ProcessingJob[] | null>(null); const [next, setNext] = useState<string | null>(null); const [failed, setFailed] = useState(false); const [counts, setCounts] = useState<Page['counts'] | null>(null);
  const [confirm, setConfirm] = useState<ProcessingJob | null>(null); const [reason, setReason] = useState('');
  // Only the answer to the latest request is shown, so a slow answer for another filter cannot replace it.
  const request = useRef(0);
  const load = useCallback(async () => { const current = ++request.current; setItems(null); setFailed(false);
    try { const r = await page(status); if (current === request.current) { setItems(r.items); setNext(r.next_cursor); setCounts(r.counts); } }
    catch (e) { if (current === request.current) { setFailed(true); await fail(e); } } }, [status, fail]);
  useEffect(() => { const timer = window.setTimeout(() => void load(), 0); return () => { window.clearTimeout(timer); request.current += 1; }; }, [load]);
  const more = () => { const current = request.current; return action.run(async () => { const r = await page(status, next || ''); if (current !== request.current) return;
    setItems((x) => [...(x || []), ...r.items.filter((n) => !x?.some((o) => o.id === n.id))]); setNext(r.next_cursor); setCounts(r.counts); }); };
  const close = useCallback(() => { setConfirm(null); setReason(''); clearDialog(); }, [clearDialog]);
  const requeue = async () => { if (!confirm) return;
    if (!await dialog.run(() => send('POST', `/admin/capture/processing/jobs/${confirm.id}/requeue`, { reason: reason.trim() }))) return;
    close(); await action.run(load, t('The job is queued again.', 'Pekerjaan masuk antrean lagi.')); };
  return <section className={card + ' space-y-3'}>
    <div><h2 className="font-bold">{t('Processing', 'Pemrosesan')}</h2>
      <p className={muted}>{t('Checks that run after an upload. Capture and the Marketplace share this queue.', 'Pemeriksaan setelah upload. Capture dan Marketplace memakai antrean yang sama.')}</p></div>
    {counts ? <dl className="grid grid-cols-2 gap-3 text-xs sm:grid-cols-4" aria-label={t('Whole queue', 'Seluruh antrean')}>{JOB_STATUSES.map((s) => <div key={s}><dt className="text-[var(--egvox-text-muted)]">{jobStatusLabel(s, t)}</dt>
      <dd className="text-lg font-bold tabular-nums">{counts[s].toLocaleString(locale === 'id' ? 'id-ID' : 'en-US')}</dd></div>)}</dl> : null}
    <div className="flex flex-wrap items-end gap-2"><Labelled label="Status" className="w-full sm:w-60"><select className={input} value={status} onChange={(e) => { clear(); setStatus(e.target.value as '' | JobStatus); }}>
      <option value="">{t('All', 'Semua')}</option>{JOB_STATUSES.map((s) => <option key={s} value={s}>{jobStatusLabel(s, t)}</option>)}</select></Labelled>
      <button type="button" className={secondaryBtn} disabled={!items && !failed} onClick={() => { clear(); void load(); }}>{t('Refresh', 'Muat ulang')}</button></div>
    <ActionNotice action={action} onVerified={failed ? load : undefined} />
    {!items ? (failed ? null : <LoadingBlock />) : !items.length ? <p className="text-sm text-[var(--egvox-text-muted)]">{status === 'dead_letter' ? t('No failed jobs', 'Tidak ada pekerjaan yang gagal') : t('No jobs with this status', 'Tidak ada pekerjaan dengan status ini')}</p>
      : <ul className="divide-y divide-[var(--egvox-border-default)] text-sm">{items.map((job) => <li key={job.id} className="flex flex-wrap items-start justify-between gap-3 py-3">
        <div className="min-w-0 flex-1 space-y-1 [overflow-wrap:anywhere]"><p className="font-semibold">{jobTypeLabel(job.job_type, t)} · {jobStatusLabel(job.status, t)}</p>
          <p className={muted}>{job.recording_id ? `${t('Capture recording', 'Rekaman Capture')} ${job.recording_id}` : t('Not a Capture recording', 'Bukan rekaman Capture')}</p>
          <p className={muted}>{t(`Attempts: ${job.attempt_count} of ${job.max_attempts}`, `Percobaan: ${job.attempt_count} dari ${job.max_attempts}`)}{job.status === 'queued' || job.status === 'retry' ? ` · ${t('Runs from', 'Berjalan mulai')} ${when(job.available_at, locale)}` : ''}</p>
          {job.last_error ? <p className="text-xs">{t('Last error', 'Galat terakhir')}: {job.last_error}</p> : null}</div>
        {job.status === 'dead_letter' ? <button type="button" className={secondaryBtn} aria-label={t(`Queue again: ${jobTypeLabel(job.job_type, t)} ${job.id.slice(0, 8)}`, `Antrekan lagi: ${jobTypeLabel(job.job_type, t)} ${job.id.slice(0, 8)}`)} onClick={() => setConfirm(job)}>{t('Queue again', 'Antrekan lagi')}</button> : null}</li>)}</ul>}
    {items && next ? <button type="button" className={secondaryBtn} disabled={action.busy} onClick={() => void more()}>{t('Load more', 'Muat lagi')}</button> : null}
    <ConfirmDialog open={Boolean(confirm)} title={t('Queue again', 'Antrekan lagi')} confirmLabel={t('Queue again', 'Antrekan lagi')} busy={dialog.busy} disabled={reason.trim().length < 5} action={dialog} onClose={close} onConfirm={() => void requeue()}>
      <p>{t('The job starts over with a full set of attempts. Fix the cause first, or it will fail again. The reason is kept in the audit log.', 'Pekerjaan dimulai lagi dengan jatah percobaan penuh. Perbaiki penyebabnya dulu agar tidak gagal lagi. Alasan disimpan di log audit.')}</p>
      {confirm?.last_error ? <p className={muted + ' [overflow-wrap:anywhere]'}>{t('Last error', 'Galat terakhir')}: {confirm.last_error}</p> : null}
      <Labelled label={t('Reason (5 to 500 characters)', 'Alasan (5 sampai 500 karakter)')}><textarea rows={3} maxLength={500} className={input} value={reason} onChange={(e) => setReason(e.target.value)} /></Labelled></ConfirmDialog>
  </section>;
};
