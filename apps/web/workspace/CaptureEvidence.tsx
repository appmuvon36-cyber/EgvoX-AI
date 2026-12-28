'use client';
// Capture C10 — automated evidence beside a recording in a QA review (FR-C-64, 65). It is advice; the reviewer decides.
import React from 'react';
import { metricLabel, QA_CLASSES, strictFailure, type CaptureEvaluation } from '@/lib/capture-admin';
import { muted, useT } from './capture-admin-ui';

export const CaptureEvidence: React.FC<{ value: CaptureEvaluation; codes: { code: string; label_en: string; label_id: string }[] }> = ({ value: e, codes }) => {
  const { t } = useT(); const box = 'mt-2 space-y-1 rounded-lg border border-[var(--egvox-border-default)] p-2 text-xs [overflow-wrap:anywhere]';
  if (e.hidden) return <div className={box}><p className="font-semibold">{t('Automated checks', 'Pemeriksaan otomatis')}</p>
    <p className={muted}>{t('The result appears after you decide, so that it does not influence you. No required check failed.', 'Hasilnya muncul setelah Anda memutuskan, agar tidak memengaruhi penilaian. Tidak ada pemeriksaan wajib yang gagal.')}</p></div>;
  if (e.id === null) return <div className={box}><p className="font-semibold">{t('Automated checks', 'Pemeriksaan otomatis')}</p>
    <p>{t('The automated checks were not finished when this recording was sent. Check the whole recording.', 'Pemeriksaan otomatis belum selesai saat rekaman ini dikirim. Periksa seluruh rekaman.')}</p></div>;
  const reasons = [...new Set((e.reason_codes || []).map((code) => { const known = codes.find((c) => c.code === code); return known ? t(known.label_en, known.label_id) : t('Another reason', 'Alasan lain'); }))];
  const shown = (v: boolean | number | null) => (typeof v === 'number' ? String(v) : v === null ? '—' : v ? t('yes', 'ya') : t('no', 'tidak'));
  const results: Record<string, string> = { pass: t('passed', 'lolos'), fail: t('failed', 'gagal'), not_evaluated: t('not measured', 'tidak terukur') };
  return <div className={box}><p className="font-semibold">{t('Automated checks', 'Pemeriksaan otomatis')}: {QA_CLASSES[e.class || ''] ? t(...QA_CLASSES[e.class || '']) : e.class}</p>
    <p className={muted}>{t('Advice only. You decide.', 'Hanya saran. Keputusan ada pada Anda.')}</p>
    {reasons.length ? <p>{t('Reasons', 'Alasan')}: {reasons.join('; ')}</p> : null}
    {strictFailure(e) ? <p className="font-semibold text-[var(--egvox-warning)]">{t('A required check failed. Accepting this recording needs a documented tolerance.', 'Pemeriksaan wajib gagal. Menerima rekaman ini perlu toleransi yang terdokumentasi.')}</p> : null}
    <ul className="grid gap-1 sm:grid-cols-2">{(e.gates || []).map((g) => <li key={g.key} className={g.result === 'fail' ? 'font-semibold' : ''}>{metricLabel(g.metric, t)}: {shown(g.value)}{g.threshold === null ? '' : ` (${g.operator === 'gte' ? t('at least', 'minimal') : t('at most', 'maksimal')} ${g.threshold})`}, {results[g.result] || g.result}</li>)}</ul></div>;
};
