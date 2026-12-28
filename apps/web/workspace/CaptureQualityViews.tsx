'use client';
// Capture C10 — versioned QA policies (FR-C-92): automated checks that advise the reviewer. Limits are owner decisions; none is suggested here.
import React, { useCallback, useEffect, useState } from 'react';
import { buildPolicy, emptyGate, emptyPolicy, metricLabel, policyProblems, policyToForm, QA_CLASSES, QA_METRICS, withMetric, type AdminQaPolicy, type GateForm, type PolicyForm, type QaPolicy } from '@/lib/capture-admin';
import { egvoxApi } from '@/lib/egvox-api';
import { ActionNotice, Checks, ConfirmDialog, Labelled, muted, PagedList, send, useCaptureAction, usePages, useT, when } from './capture-admin-ui';
import { card, input, primaryBtn, secondaryBtn } from './recruitment-ui';

type Reason = { code: string; label_en: string; label_id: string };
type Draft = { id: string | null; newId: string; form: PolicyForm };
const CHOICES = Object.keys(QA_CLASSES).filter((k) => k !== 'ACCEPTED');

const PolicyEditor: React.FC<{ initial: Draft; reasons: Reason[]; onClose: () => void; onSaved: () => void }> = ({ initial, reasons, onClose, onSaved }) => {
  const { t } = useT(); const action = useCaptureAction(); const [f, setF] = useState(initial.form); const [problems, setProblems] = useState<string[]>([]);
  const change = (patch: Partial<PolicyForm>) => { setProblems([]); action.clear(); setF({ ...f, ...patch }); };
  const edit = (n: number, next: GateForm) => change({ gates: f.gates.map((g, i) => (i === n ? next : g)) });
  const save = async () => { const found = policyProblems(f, t); setProblems(found);
    if (!found.length && await action.run(() => send(initial.id ? 'PUT' : 'POST', '/admin/capture/qa-policies' + (initial.id ? `/${initial.id}` : ''), { policy: buildPolicy(f, initial.id || initial.newId) }))) onSaved(); };
  const undecided = t('Leave empty while undecided.', 'Kosongkan bila belum diputuskan.');
  return <form className="space-y-4 rounded-xl border border-[var(--egvox-border-default)] p-4" onSubmit={(e) => { e.preventDefault(); void save(); }}>
    <h3 className="text-sm font-bold">{initial.id ? t('Edit draft rules', 'Ubah draf aturan') : t('New draft rules', 'Draf aturan baru')}</h3>
    <div className="grid gap-3 sm:grid-cols-3"><Labelled label={t('Version', 'Versi')}><input type="number" required min={1} step={1} className={input} value={f.version} onChange={(e) => change({ version: e.target.value })} /></Labelled>
      <Labelled label={t('Waiting time for automated checks (minutes)', 'Batas tunggu pemeriksaan otomatis (menit)')} hint={t('Needed to publish. After it, the recording can be sent without the checks.', 'Wajib untuk menerbitkan. Setelah lewat, rekaman dapat dikirim tanpa hasil pemeriksaan.')}><input type="number" min={1} step={1} className={input} value={f.deadline} onChange={(e) => change({ deadline: e.target.value })} /></Labelled>
      <Labelled label={t('Share with a full, unaided review (%)', 'Bagian yang ditinjau penuh tanpa bantuan (%)')} hint={t('Empty means every recording.', 'Kosong berarti semua rekaman.')}><input type="number" min={0} max={100} step={0.1} className={input} value={f.fullReview} onChange={(e) => change({ fullReview: e.target.value })} /></Labelled></div>
    <ol className="space-y-4">{f.gates.map((g, n) => { const isNumber = QA_METRICS[g.metric]?.number ?? Boolean(g.operator); return <li key={n}><fieldset className="min-w-0 space-y-3 border-t border-[var(--egvox-border-default)] pt-3"><legend className="float-left text-xs font-bold">{t('Check', 'Pemeriksaan')} {n + 1}</legend>
      <div className="clear-both grid gap-3 sm:grid-cols-3"><Labelled label={t('What is checked', 'Yang diperiksa')}><select required className={input} value={g.metric} onChange={(e) => edit(n, withMetric(g, e.target.value))}><option value="">{t('Choose', 'Pilih')}</option>
          {g.metric && !QA_METRICS[g.metric] ? <option value={g.metric}>{metricLabel(g.metric, t)}</option> : null}{Object.keys(QA_METRICS).map((m) => <option key={m} value={m}>{metricLabel(m, t)}</option>)}</select></Labelled>
        <Labelled label={t('If it fails', 'Bila gagal')}><select required className={input} value={g.on_fail} onChange={(e) => edit(n, { ...g, on_fail: e.target.value })}><option value="">{t('Choose', 'Pilih')}</option>{CHOICES.map((c) => <option key={c} value={c}>{t(...QA_CLASSES[c])}</option>)}</select></Labelled>
        <Labelled label={t('Check key', 'Kunci pemeriksaan')}><input required maxLength={60} className={input} value={g.key} onChange={(e) => edit(n, { ...g, key: e.target.value })} /></Labelled>
        {isNumber ? <><Labelled label={t('Passes when the value is', 'Lolos bila nilainya')}><select required className={input} value={g.operator} onChange={(e) => edit(n, { ...g, operator: e.target.value as GateForm['operator'] })}><option value="">{t('Choose', 'Pilih')}</option><option value="gte">{t('at least', 'minimal')}</option><option value="lte">{t('at most', 'maksimal')}</option></select></Labelled>
          <Labelled label={t('Limit', 'Batas')} hint={undecided}><input type="number" min={1} step={1} className={input} value={g.threshold} onChange={(e) => edit(n, { ...g, threshold: e.target.value })} /></Labelled></> : null}</div>
      <details><summary className="cursor-pointer text-xs font-semibold">{t('Reasons shown to the reviewer', 'Alasan yang dilihat peninjau')}: {g.reason_codes.length}</summary><div className="mt-2"><Checks label={t('Reasons', 'Alasan')} value={g.reason_codes} onChange={(reason_codes) => edit(n, { ...g, reason_codes })}
        options={[...reasons.map((r) => [r.code, t(r.label_en, r.label_id)] as [string, string]), ...g.reason_codes.filter((c) => !reasons.some((r) => r.code === c)).map((c) => [c, c.replaceAll('_', ' ')] as [string, string])]} /></div></details>
      <div className="flex flex-wrap items-center justify-between gap-3"><label className="flex min-h-8 items-center gap-2 text-xs"><input type="checkbox" checked={g.enabled} onChange={(e) => edit(n, { ...g, enabled: e.target.checked })} />{t('Active', 'Aktif')}</label>
        <button type="button" className={secondaryBtn} disabled={f.gates.length === 1} aria-label={t(`Remove check ${n + 1}`, `Hapus pemeriksaan ${n + 1}`)} onClick={() => change({ gates: f.gates.filter((_, i) => i !== n) })}>{t('Remove', 'Hapus')}</button></div></fieldset></li>; })}</ol>
    <button type="button" className={secondaryBtn} disabled={f.gates.length >= 200} onClick={() => change({ gates: [...f.gates, emptyGate()] })}>{t('Add check', 'Tambah pemeriksaan')}</button>
    {problems.length ? <ul role="alert" className="list-disc space-y-1 pl-5 text-xs text-[var(--egvox-danger)]">{problems.map((x) => <li key={x}>{x}</li>)}</ul> : null}<ActionNotice action={action} />
    <div className="flex flex-wrap gap-2"><button className={primaryBtn} disabled={action.busy}>{t('Save draft', 'Simpan draf')}</button><button type="button" className={secondaryBtn} disabled={action.busy} onClick={onClose}>{t('Cancel', 'Batal')}</button></div></form>;
};

const PolicySummary: React.FC<{ policy: QaPolicy }> = ({ policy }) => { const { t } = useT(); const { evidence_deadline_minutes: deadline, full_review_permille: share } = policy.routing; const open = t('not decided', 'belum diputuskan');
  return <div className="space-y-2 border-l-2 border-[var(--egvox-border-default)] pl-3 text-xs [overflow-wrap:anywhere]"><p>{t('Waiting time', 'Batas tunggu')}: {typeof deadline === 'number' ? `${deadline} ${t('minutes', 'menit')}` : open} · {t('Full, unaided review', 'Tinjauan penuh tanpa bantuan')}: {typeof share === 'number' ? `${share / 10}%` : t('all recordings', 'semua rekaman')}</p>
    <ul className="space-y-1">{policy.gates.map(({ condition: c, ...g }) => <li key={g.key}><span className="font-semibold">{metricLabel(c.metric, t)}{c.operator === 'is_true' ? '' : ` ${c.operator === 'gte' ? t('at least', 'minimal') : t('at most', 'maksimal')} ${typeof c.threshold === 'number' ? c.threshold : `(${open})`}`}</span>
      <span className="text-[var(--egvox-text-muted)]"> · {t('if it fails', 'bila gagal')}: {QA_CLASSES[g.on_fail] ? t(...QA_CLASSES[g.on_fail]) : g.on_fail}{g.enabled ? '' : ` · ${t('off', 'nonaktif')}`}</span></li>)}</ul></div>; };

export const CaptureQualityView: React.FC = () => {
  const { t, locale } = useT(); const pages = usePages<AdminQaPolicy>('/admin/capture/qa-policies'); const dialog = useCaptureAction(); const { clear } = dialog; const { fail } = pages.action;
  const [reasons, setReasons] = useState<Reason[]>([]); const [draft, setDraft] = useState<Draft | null>(null); const [confirm, setConfirm] = useState<AdminQaPolicy | null>(null); const close = useCallback(() => { setConfirm(null); clear(); }, [clear]);
  useEffect(() => { let active = true; void egvoxApi<{ items: Reason[] }>('/qa/reason-codes').then((r) => { if (active) setReasons(r.items.filter((x) => x.code !== 'dispute_decision')); }).catch((e) => { if (active) void fail(e); }); return () => { active = false; }; }, [fail]);
  const version = Math.max(0, ...(pages.items || []).map((p) => p.policy.version)) + 1; const start = (form: PolicyForm) => setDraft({ id: null, newId: crypto.randomUUID(), form });
  const publish = async () => { if (!confirm || !await dialog.run(() => send('POST', `/admin/capture/qa-policies/${confirm.id}/publish`))) return;
    close(); await pages.action.run(pages.load, t('Rules published.', 'Aturan diterbitkan.')); };
  return <section className={card + ' space-y-3'}><div className="flex flex-wrap items-start justify-between gap-3"><div className="w-full min-w-0 sm:w-auto sm:flex-1"><h2 className="font-bold">{t('Quality rules', 'Aturan kualitas')}</h2>
    <p className={muted}>{t('Automated checks that advise the reviewer of a recording. They never accept or reject; a person always decides. A task uses rules only when you choose them in its draft.', 'Pemeriksaan otomatis yang memberi saran kepada peninjau rekaman. Pemeriksaan ini tidak pernah menerima atau menolak; keputusan selalu dibuat orang. Task memakai aturan hanya bila dipilih di drafnya.')}</p></div>
    {draft ? null : <button type="button" className={primaryBtn} disabled={!pages.items} onClick={() => start(emptyPolicy(version))}>{t('Create draft rules', 'Buat draf aturan')}</button>}</div>
    {draft ? <PolicyEditor key={draft.id || draft.newId} initial={draft} reasons={reasons} onClose={() => setDraft(null)} onSaved={() => { setDraft(null); void pages.action.run(pages.load, t('Draft saved.', 'Draf disimpan.')); }} /> : null}
    <PagedList pages={pages} empty={t('No quality rules yet. Every recording is reviewed by a person.', 'Belum ada aturan kualitas. Semua rekaman ditinjau orang.')} render={(p) => { const v = p.policy.version; return <li key={p.id} className="space-y-3 py-3"><div className="flex flex-wrap items-start justify-between gap-3"><div className="w-full min-w-0 sm:w-auto sm:flex-1 [overflow-wrap:anywhere]">
      <p className="font-semibold">{t('Version', 'Versi')} {v} · {p.status === 'published' ? t('Published', 'Terbit') : t('Draft', 'Draf')}</p><p className={muted}>ID {p.id}{p.published_at ? ` · ${when(p.published_at, locale)}` : ''}</p></div>
      <div className="flex flex-wrap gap-2">{p.status === 'draft' ? <><button type="button" className={secondaryBtn} disabled={Boolean(draft)} aria-label={t(`Edit version ${v}`, `Ubah versi ${v}`)} onClick={() => setDraft({ id: p.id, newId: p.id, form: policyToForm(p.policy) })}>{t('Edit', 'Ubah')}</button>
        <button type="button" className={primaryBtn} disabled={Boolean(draft)} aria-label={t(`Publish version ${v}`, `Terbitkan versi ${v}`)} onClick={() => setConfirm(p)}>{t('Publish', 'Terbitkan')}</button></>
        : <button type="button" className={secondaryBtn} disabled={Boolean(draft)} aria-label={t(`New version from version ${v}`, `Versi baru dari versi ${v}`)} onClick={() => start({ ...policyToForm(p.policy), version: String(version) })}>{t('New version', 'Versi baru')}</button>}</div></div><PolicySummary policy={p.policy} /></li>; }} />
    <ConfirmDialog open={Boolean(confirm)} title={t('Publish rules', 'Terbitkan aturan')} confirmLabel={t('Publish', 'Terbitkan')} busy={dialog.busy} action={dialog} onClose={close} onConfirm={() => void publish()}>
      <p>{t('Published rules can no longer be changed. New task drafts can then use them; existing tasks stay as they are.', 'Aturan yang terbit tidak dapat diubah lagi. Draf task baru lalu dapat memakainya; task yang sudah ada tidak berubah.')}</p>{confirm ? <div className="max-h-72 overflow-y-auto"><PolicySummary policy={confirm.policy} /></div> : null}</ConfirmDialog></section>;
};
