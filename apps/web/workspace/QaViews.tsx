'use client';
// Phase 11 — Data QA & Acceptance (Master PRD §9, §12.3, Scenario F). Every value comes from FastAPI: review batches,
// technical findings against the bound capture specification, conflict-checked reviewer assignments, reason-coded
// decisions, acceptance evidence with released payable amounts, and the structured dispute lifecycle. No free-form chat:
// dispute communication is a typed statement attached to each lifecycle event.
import React, { useCallback, useEffect, useState } from 'react';
import { strictFailure, type CaptureEvaluation } from '@/lib/capture-admin';
import { egvoxApi } from '@/lib/egvox-api';
import { useAppState } from '@/lib/hooks/useAppState';
import { CaptureEvidence } from './CaptureEvidence';
import { activeVendorOrg } from './RecruitmentViews';
import { card, formatMinor, idempotencyKey, input, LoadingBlock, Notice, primaryBtn, secondaryBtn, StatusPill } from './recruitment-ui';
import { statusLabel } from '@/packages/i18n/status-labels';

type ReviewRow = { id: string; work_order_id: string; work_order_code: string; milestone_sequence: number; status: string; review_due_at: string; submitted_at: string;
  overdue: boolean; items: number; pending: number; accepted: number; rework: number; rejected: number; reviewer_type: string | null; assigned_to_me: boolean | null };
type Record_ = { id: string; kind: string; review_id: string; accepted_count: number; rework_count: number; rejected_count: number; direction: string; currency: string;
  gross_minor: number; net_minor: number; capped_minor?: number; payment_status: string; payment_status_reason: string | null; evidence_sha256?: string; created_at: string; work_order_code?: string };
type DisputeRow = { id: string; review_id: string; opener_role: string; category: string; status: string; decision_outcome: string | null; appeal_count: number; created_at: string;
  work_order_code?: string; assigned_to_me?: boolean; items?: number };
type Milestone = { id: string; sequence: number; title: string; amount_minor: number; currency: string; released_minor: number };
type Eligible = { media_file_id: string; title: string; version: number; duration_ms: number | null; width: number | null; height: number | null; reworks_used: number };
type WoQa = { work_order: { id: string; code: string; status: string; currency: string }; viewer_role: string; terms: { price_basis: string; volume: number; units: string;
  revision_limit: number; acceptance_criteria: string[]; review_sla_hours: number; unit_basis: string }; milestones: Milestone[]; reviews: ReviewRow[];
  acceptance_records: Record_[]; disputes: DisputeRow[]; eligible_files: Eligible[]; totals: { allocated_gross_minor: number; accepted_units_milli: number; released_net_minor: number } };
type Check = { field: string; requirement: string; outcome: string; expected: unknown; actual: unknown; detail?: string };
type Item = { id: string; media_file_id: string; version_id: string; status: string; active: boolean; technical_outcome: string; technical_results: Check[]; title: string;
  version: number; width: number | null; height: number | null; frame_rate: number | null; duration_ms: number | null; reworks_used: number; capture_evaluation?: CaptureEvaluation | null };
type Decision = { id: string; item_id: string; decision: string; reason_codes: string[]; notes: string; criteria_results: { criterion: string; result: string }[];
  evidence: { at_ms: number | null; note: string }[]; tolerance_note: string | null; revision_number: number; created_at: string };
type Review = ReviewRow & { contributor_user_id: string; organization_id: string; revision_limit: number; spec_version_id: string; work_order: { id: string; code: string; currency: string };
  terms: { acceptance_criteria: string[]; revision_limit: number; price_basis: string; units: string };
  specification: { title: string; version: number; fields: Record<string, { requirement: string; value: unknown }>; sop_title: string | null; sop_body: string | null; sop_version: number | null } | null;
  items: Item[]; decisions: Decision[]; assignment: { id: string; reviewer_type: string; reviewer_user_id: string; status: string } | null;
  assignment_history: { id: string; reviewer_type: string; status: string; conflict_checks: { check: string; passed: boolean }[]; release_reason: string | null; created_at: string }[];
  acceptance_record: { id: string; payment_status: string; payment_status_reason: string | null; gross_minor: number; net_minor: number; evidence_sha256: string } | null;
  can_decide: boolean; can_finalize: boolean };
type ReasonCode = { code: string; layer: string; label_en: string; label_id: string; decisions: string[]; status: string };
type DisputeEvent = { id: string; actor_role: string; event_type: string; statement: string; evidence_refs: { type: string; value: string }[]; created_at: string };
type DisputeDetail = DisputeRow & { claim: string; work_order_code: string; decision_rationale: string | null; viewer_role: string; contributor_accepted_at: string | null;
  organization_accepted_at: string | null; resolution: string | null; assigned_to: string | null;
  items: { id: string; status: string; title: string; original_decision: string | null; reason_codes: string[] | null }[]; events: DisputeEvent[];
  adjustment: { direction: string; gross_minor: number; net_minor: number; currency: string; payment_status: string; payment_status_reason: string | null } | null };

const errorText = (e: unknown, fallback: string) => (e instanceof Error ? e.message : fallback);
const post = <T,>(path: string, body: unknown, idem = false) => egvoxApi<T>(path, { method: 'POST', body: JSON.stringify(body), headers: idem ? { 'Idempotency-Key': idempotencyKey() } : undefined });
const fmtDate = (v: string | null | undefined) => (v ? new Date(v).toLocaleString() : '—');
const valueText = (v: unknown) => (Array.isArray(v) ? v.join(', ') : v === null || v === undefined || v === '' ? '—' : String(v));
const outcomeTone = (o: string) => (o === 'fail' ? 'text-red-700' : o === 'warning' ? 'text-amber-700' : 'text-emerald-700');

function useReasonCodes() {
  const [codes, setCodes] = useState<ReasonCode[]>([]);
  useEffect(() => { let active = true; void egvoxApi<{ items: ReasonCode[] }>('/qa/reason-codes').then((r) => { if (active) setCodes(r.items || []); }).catch(() => undefined); return () => { active = false; }; }, []);
  return codes;
}

const Counts: React.FC<{ r: ReviewRow; id: boolean }> = ({ r, id }) => <span className="text-xs text-[var(--egvox-text-muted)]">
  {r.items} {id ? 'file' : 'files'} · {r.accepted} {id ? 'diterima' : 'accepted'} · {r.rework} rework · {r.rejected} {id ? 'ditolak' : 'rejected'}{r.pending ? ` · ${r.pending} pending` : ''}</span>;

const ReviewRows: React.FC<{ items: ReviewRow[]; id: boolean; onOpen?: (r: ReviewRow) => void; onClaim?: (r: ReviewRow) => void; showWo?: boolean }> = ({ items, id, onOpen, onClaim, showWo }) =>
  <div className="divide-y divide-[var(--egvox-border-default)]">{items.map((r) => <div key={r.id} className="flex flex-wrap items-center justify-between gap-2 py-2 text-sm">
    <span><span className="font-semibold">{showWo ? r.work_order_code + ' · ' : ''}Milestone {r.milestone_sequence}</span>{r.overdue && <span className="ml-2 rounded bg-red-50 px-1.5 py-0.5 text-[11px] font-semibold text-red-700">{id ? 'Lewat SLA' : 'Overdue'}</span>}
      <span className="block"><Counts r={r} id={id} /></span><span className="block text-[11px] text-[var(--egvox-text-muted)]">{id ? 'Dikirim' : 'Submitted'} {fmtDate(r.submitted_at)} · SLA {fmtDate(r.review_due_at)}{r.reviewer_type ? ' · ' + r.reviewer_type.replace('_', ' ') : ''}</span></span>
    <span className="flex items-center gap-2"><StatusPill value={r.status} />
      {onClaim && ['submitted', 'in_review'].includes(r.status) && !r.reviewer_type && <button type="button" className={secondaryBtn} onClick={() => onClaim(r)}>{id ? 'Ambil review' : 'Claim review'}</button>}
      {onOpen && <button type="button" className={secondaryBtn} onClick={() => onOpen(r)}>{id ? 'Buka' : 'Open'}</button>}</span></div>)}
    {!items.length && <p className="py-3 text-sm text-[var(--egvox-text-muted)]">{id ? 'Belum ada batch review.' : 'No review batches yet.'}</p>}</div>;

const RecordRows: React.FC<{ items: Record_[]; locale: string; onRetry?: (r: Record_) => void }> = ({ items, locale, onRetry }) => {
  const id = locale === 'id';
  return <div className="divide-y divide-[var(--egvox-border-default)]">{items.map((r) => <div key={r.id} className="flex flex-wrap items-center justify-between gap-2 py-2 text-sm">
    <span><span className="font-semibold">{r.work_order_code ? r.work_order_code + ' · ' : ''}{r.kind === 'dispute_adjustment' ? (id ? 'Penyesuaian sengketa' : 'Dispute adjustment') : (id ? 'Penerimaan batch' : 'Batch acceptance')}</span>
      <span className="block text-xs text-[var(--egvox-text-muted)]">{r.accepted_count} {id ? 'diterima' : 'accepted'} · {r.rework_count} rework · {r.rejected_count} {id ? 'ditolak' : 'rejected'} · {fmtDate(r.created_at)}</span>
      {r.payment_status_reason && <span className="block text-xs text-[var(--egvox-text-secondary)]">{r.payment_status_reason}</span>}
      {r.evidence_sha256 && <span className="block font-mono text-[10px] text-[var(--egvox-text-muted)]">evidence sha256 {r.evidence_sha256.slice(0, 16)}…</span>}</span>
    <span className="text-right"><span className="block font-semibold tabular-nums">{r.direction === 'reversal' ? '−' : ''}{formatMinor(r.gross_minor, r.currency, locale)} gross</span>
      <span className="block text-xs tabular-nums text-[var(--egvox-text-secondary)]">{formatMinor(r.net_minor, r.currency, locale)} net</span>
      <span className="mt-1 inline-flex items-center gap-2"><StatusPill value={r.payment_status} />{onRetry && r.payment_status === 'release_blocked' && <button type="button" className={secondaryBtn} onClick={() => onRetry(r)}>{id ? 'Coba rilis lagi' : 'Retry release'}</button>}</span></span></div>)}
    {!items.length && <p className="py-3 text-sm text-[var(--egvox-text-muted)]">{id ? 'Belum ada catatan penerimaan.' : 'No acceptance records yet.'}</p>}</div>;
};

// ----------------------------------------------------------------------------------------------- review workspace
export const QaReviewWorkspace: React.FC<{ reviewId: string; onChanged?: () => void; onClose?: () => void }> = ({ reviewId, onChanged, onClose }) => {
  const { locale } = useAppState(); const id = locale === 'id'; const codes = useReasonCodes();
  const [r, setR] = useState<Review | null>(null); const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const [form, setForm] = useState<Record<string, { decision: string; codes: string[]; notes: string; criteria: string[]; at: string; mark: string; tolerance: string }>>({});
  const [reason, setReason] = useState('');
  const load = useCallback(() => egvoxApi<Review>('/qa/reviews/' + reviewId), [reviewId]);
  useEffect(() => { let active = true; void load().then((x) => { if (active) setR(x); }).catch((e) => { if (active) setError(errorText(e, (id?'Tidak dapat memuat review':'Unable to load review'))); }); return () => { active = false; }; }, [id, load]);
  const act = async (fn: () => Promise<unknown>, ok: string) => { setError(''); setNotice(''); try { await fn(); setNotice(ok); setR(await load()); onChanged?.(); } catch (e) { setError(errorText(e, (id?'Aksi gagal':'Action failed'))); } };
  if (!r) return error ? <Notice error={error} /> : <LoadingBlock />;
  const criteria = r.terms.acceptance_criteria || [];
  const f = (itemId: string) => form[itemId] || { decision: 'accepted', codes: [], notes: '', criteria: criteria.map(() => 'pass'), at: '', mark: '', tolerance: '' };
  const setF = (itemId: string, patch: Partial<ReturnType<typeof f>>) => setForm({ ...form, [itemId]: { ...f(itemId), ...patch } });
  const decisionFor = (itemId: string) => r.decisions.find((d) => d.item_id === itemId);
  const download = async (it: Item) => { setError(''); try { const res = await post<{ url: string }>('/media/versions/' + it.version_id + '/download-url', { purpose: 'qa_review', reason: reason || (id?'Review QA yang ditugaskan':'Assigned QA review') }); window.open(res.url, '_blank', 'noopener'); } catch (e) { setError(errorText(e, (id?'Unduhan tidak diizinkan':'Download not permitted'))); } };
  return <section className={card + ' space-y-4'}>
    <div className="flex flex-wrap items-start justify-between gap-2"><div><h2 className="font-bold">{r.work_order.code} · Milestone {r.milestone_sequence}</h2>
      <p className="text-xs text-[var(--egvox-text-muted)]">{id ? 'Batas revisi' : 'Revision limit'} {r.revision_limit} · SLA {fmtDate(r.review_due_at)} · {r.terms.price_basis} ({r.terms.units})</p></div>
      <span className="flex items-center gap-2"><StatusPill value={r.status} />{onClose && <button type="button" className={secondaryBtn} onClick={onClose}>{id ? 'Tutup' : 'Close'}</button>}</span></div>
    <Notice error={error} notice={notice} />
    {r.specification && <details className="rounded-xl border border-[var(--egvox-border-default)] p-3 text-xs"><summary className="cursor-pointer font-semibold">{id ? 'Spesifikasi terikat' : 'Bound specification'}: {r.specification.title} v{r.specification.version}{r.specification.sop_version ? ` · SOP v${r.specification.sop_version}` : ''}</summary>
      <table className="mt-2 w-full text-left"><tbody>{Object.entries(r.specification.fields).filter(([, v]) => v.requirement !== 'not_applicable').map(([k, v]) => <tr key={k} className="border-t border-[var(--egvox-border-default)]"><td className="py-1 pr-2 font-semibold">{k.replaceAll('_', ' ')}</td><td className="py-1 pr-2">{v.requirement}</td><td className="py-1">{valueText(v.value)}</td></tr>)}</tbody></table>
      {r.specification.sop_body && <p className="mt-2 whitespace-pre-wrap">{r.specification.sop_body}</p>}</details>}
    <div><h3 className="text-sm font-semibold">{id ? 'Kriteria penerimaan Work Order' : 'Work Order acceptance criteria'}</h3><ul className="mt-1 list-disc pl-5 text-xs">{criteria.map((c) => <li key={c}>{c}</li>)}</ul></div>
    {r.assignment && <p className="text-xs text-[var(--egvox-text-secondary)]">{id ? 'Reviewer aktif' : 'Active reviewer'}: {r.assignment.reviewer_type.replace('_', ' ')} · {r.assignment.status}</p>}
    {r.can_decide && <label className="block text-xs font-semibold">{id ? 'Alasan akses media (dicatat di log akses)' : 'Media access reason (recorded in the access log)'}<input value={reason} maxLength={500} onChange={(e) => setReason(e.target.value)} className={input} placeholder={id ? 'Review QA yang ditugaskan' : 'Assigned QA review'} /></label>}
    <div className="space-y-3">{r.items.filter((i) => i.active).map((it) => { const d = decisionFor(it.id); const st = f(it.id); const allowed = codes.filter((c) => c.decisions.includes(st.decision));
      return <div key={it.id} className="rounded-xl border border-[var(--egvox-border-default)] p-3">
        <div className="flex flex-wrap items-center justify-between gap-2 text-sm"><span><span className="font-semibold">{it.title}</span> <span className="text-xs text-[var(--egvox-text-muted)]">v{it.version} · {it.width && it.height ? `${it.width}×${it.height}` : '—'} · {it.frame_rate ?? '—'} fps · {it.duration_ms ? Math.round(it.duration_ms / 1000) + ' s' : '—'} · {id ? 'revisi terpakai' : 'reworks used'} {it.reworks_used}/{r.revision_limit}</span></span>
          <span className="flex items-center gap-2"><span className={'text-xs font-semibold ' + outcomeTone(it.technical_outcome)}>{id ? 'Teknis' : 'Technical'}: {it.technical_outcome}</span><StatusPill value={it.status} />
            {r.can_decide && <button type="button" className={secondaryBtn} onClick={() => void download(it)}>{id ? 'Unduh untuk QA' : 'Download for QA'}</button>}</span></div>
        <ul className="mt-2 grid gap-1 text-xs sm:grid-cols-2">{it.technical_results.map((c) => <li key={c.field} className={outcomeTone(c.outcome)}>{c.field.replaceAll('_', ' ')}: {valueText(c.actual)} {id ? 'vs' : 'vs'} {valueText(c.expected)} ({c.requirement}{c.detail ? ', ' + c.detail : ''})</li>)}
          {!it.technical_results.length && <li className="text-[var(--egvox-text-muted)]">{id ? 'Tidak ada field teknis yang dapat diperiksa otomatis.' : 'No automatically verifiable fields.'}</li>}</ul>
        {it.capture_evaluation ? <CaptureEvidence value={it.capture_evaluation} codes={codes} /> : null}
        {d ? <div className="mt-2 rounded-lg bg-[var(--egvox-bg-subtle)] p-2 text-xs"><p className="font-semibold">{d.decision}{d.reason_codes.length ? ' · ' + d.reason_codes.join(', ') : ''}{d.revision_number ? ` · rev ${d.revision_number}` : ''}</p>
          {d.notes && <p className="mt-1">{d.notes}</p>}{d.tolerance_note && <p className="mt-1">{id ? 'Toleransi' : 'Tolerance'}: {d.tolerance_note}</p>}
          {d.evidence.map((e, n) => <p key={n} className="mt-1">@{e.at_ms !== null ? Math.round(e.at_ms / 1000) + 's' : '—'} {e.note}</p>)}</div>
        : r.can_decide && it.status === 'pending' && <form className="mt-3 grid gap-2" onSubmit={(e) => { e.preventDefault();
            const evidence = st.mark.trim() ? [{ at_ms: st.at === '' ? null : Math.round(Number(st.at) * 1000), note: st.mark.trim() }] : [];
            void act(() => post('/qa/reviews/' + r.id + '/decisions', { item_id: it.id, decision: st.decision, reason_codes: st.decision === 'accepted' ? [] : st.codes, notes: st.notes,
              criteria_results: criteria.map((c, n) => ({ criterion: c, result: st.criteria[n] || 'pass' })), evidence, tolerance_note: st.tolerance.trim() || null }, true), id ? 'Keputusan dicatat.' : 'Decision recorded.'); }}>
          <div className="grid gap-2 md:grid-cols-3"><label className="text-xs font-semibold">{id ? 'Keputusan' : 'Decision'}<select value={st.decision} onChange={(e) => setF(it.id, { decision: e.target.value, codes: [] })} className={input}>
            <option value="accepted">{statusLabel('accepted', locale)}</option><option value="rework" disabled={it.reworks_used >= r.revision_limit}>rework{it.reworks_used >= r.revision_limit ? (id ? ' (batas revisi)' : ' (revision limit)') : ''}</option><option value="rejected">{statusLabel('rejected', locale)}</option></select></label>
            {criteria.map((c, n) => <label key={c} className="text-xs font-semibold">{c}<select value={st.criteria[n] || 'pass'} onChange={(e) => { const next = [...st.criteria]; next[n] = e.target.value; setF(it.id, { criteria: next }); }} className={input}><option value="pass">{statusLabel('pass', locale)}</option><option value="fail">{statusLabel('fail', locale)}</option><option value="not_applicable">{statusLabel('not_applicable', locale)}</option></select></label>)}</div>
          {st.decision !== 'accepted' && <fieldset className="text-xs"><legend className="font-semibold">{id ? 'Kode alasan (wajib)' : 'Reason codes (required)'}</legend><div className="mt-1 grid gap-1 sm:grid-cols-2">{allowed.map((c) => <label key={c.code} className="flex items-center gap-2">
            <input type="checkbox" checked={st.codes.includes(c.code)} onChange={(e) => setF(it.id, { codes: e.target.checked ? [...st.codes, c.code] : st.codes.filter((x) => x !== c.code) })} />{id ? c.label_id : c.label_en} <span className="text-[var(--egvox-text-muted)]">({c.layer})</span></label>)}</div></fieldset>}
          <label className="text-xs font-semibold">{st.decision === 'accepted' ? (id ? 'Catatan (opsional)' : 'Notes (optional)') : (id ? 'Bukti / catatan (min. 10 karakter)' : 'Evidence notes (min. 10 characters)')}<textarea value={st.notes} maxLength={4000} required={st.decision !== 'accepted'} minLength={st.decision !== 'accepted' ? 10 : undefined} onChange={(e) => setF(it.id, { notes: e.target.value })} className={input + ' min-h-16'} /></label>
          <div className="grid gap-2 md:grid-cols-[120px_1fr]"><label className="text-xs font-semibold">{id ? 'Detik ke-' : 'At second'}<input type="number" min={0} value={st.at} onChange={(e) => setF(it.id, { at: e.target.value })} className={input} /></label>
            <label className="text-xs font-semibold">{id ? 'Penanda bukti' : 'Evidence mark'}<input value={st.mark} maxLength={500} onChange={(e) => setF(it.id, { mark: e.target.value })} className={input} /></label></div>
          {(st.decision === 'accepted' && (it.technical_outcome === 'fail' || st.criteria.includes('fail') || strictFailure(it.capture_evaluation))) && <label className="text-xs font-semibold">{id ? 'Toleransi yang terdokumentasi (wajib)' : 'Documented tolerance (required)'}<input required minLength={10} value={st.tolerance} onChange={(e) => setF(it.id, { tolerance: e.target.value })} className={input} /></label>}
          <div><button className={primaryBtn} disabled={st.decision !== 'accepted' && !st.codes.length}>{id ? 'Simpan keputusan' : 'Save decision'}</button></div></form>}
      </div>; })}</div>
    {r.acceptance_record && <p className="rounded-xl border border-emerald-200 bg-emerald-50 p-3 text-xs text-emerald-900">{id ? 'Bukti penerimaan' : 'Acceptance evidence'} · {r.acceptance_record.payment_status} · {formatMinor(r.acceptance_record.gross_minor, r.work_order.currency, locale)} gross · {formatMinor(r.acceptance_record.net_minor, r.work_order.currency, locale)} net · sha256 {r.acceptance_record.evidence_sha256.slice(0, 16)}…{r.acceptance_record.payment_status_reason ? ' · ' + r.acceptance_record.payment_status_reason : ''}</p>}
    <div className="flex flex-wrap gap-2">
      {r.can_finalize && <button type="button" className={primaryBtn} onClick={() => void act(() => post('/qa/reviews/' + r.id + '/finalize', {}, true), id ? 'Batch difinalisasi; unit yang diterima dirilis ke payable.' : 'Batch finalized; accepted units released to payable.')}>{id ? 'Finalisasi batch' : 'Finalize batch'}</button>}
      {r.assignment && r.can_decide && <button type="button" className={secondaryBtn} onClick={() => { const why = window.prompt(id ? 'Alasan melepas penugasan' : 'Reason for releasing the assignment'); if (why && why.trim().length >= 5) void act(() => post('/qa/assignments/' + r.assignment!.id + '/release', { reason: why.trim() }), id ? 'Penugasan dilepas.' : 'Assignment released.'); }}>{id ? 'Lepas penugasan' : 'Release assignment'}</button>}</div>
    {r.assignment_history.length > 0 && <details className="text-xs"><summary className="cursor-pointer font-semibold">{id ? 'Riwayat penugasan & cek konflik' : 'Assignment history & conflict checks'}</summary>
      <ul className="mt-1 space-y-1">{r.assignment_history.map((a) => <li key={a.id}>{fmtDate(a.created_at)} · {a.reviewer_type.replace('_', ' ')} · {a.status} · {a.conflict_checks.map((c) => `${c.check}: ${c.passed ? 'ok' : 'fail'}`).join(', ')}{a.release_reason ? ' · ' + a.release_reason : ''}</li>)}</ul></details>}
  </section>;
};

// --------------------------------------------------------------------------------------------------- disputes
export const DisputePanel: React.FC<{ disputeId: string; admin?: boolean; onChanged?: () => void; onClose?: () => void }> = ({ disputeId, admin, onChanged, onClose }) => {
  const { locale } = useAppState(); const id = locale === 'id';
  const [d, setD] = useState<DisputeDetail | null>(null); const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const [statement, setStatement] = useState(''); const [digest, setDigest] = useState(''); const [decision, setDecision] = useState({ outcome: 'upheld', rationale: '', items: [] as string[] });
  const load = useCallback(() => egvoxApi<DisputeDetail>((admin ? '/admin/disputes/' : '/qa/disputes/') + disputeId), [disputeId, admin]);
  useEffect(() => { let active = true; void load().then((x) => { if (active) setD(x); }).catch((e) => { if (active) setError(errorText(e, (id?'Tidak dapat memuat sengketa':'Unable to load dispute'))); }); return () => { active = false; }; }, [id, load]);
  const act = async (fn: () => Promise<unknown>, ok: string) => { setError(''); setNotice(''); try { await fn(); setNotice(ok); setStatement(''); setD(await load()); onChanged?.(); } catch (e) { setError(errorText(e, (id?'Aksi gagal':'Action failed'))); } };
  if (!d) return error ? <Notice error={error} /> : <LoadingBlock />;
  const party = d.viewer_role === 'contributor' || d.viewer_role === 'organization';
  const accepted = d.viewer_role === 'contributor' ? d.contributor_accepted_at : d.organization_accepted_at;
  return <section className={card + ' space-y-3'}>
    <div className="flex flex-wrap items-start justify-between gap-2"><div><h3 className="font-bold">{d.work_order_code} · {d.category.replace('_', ' ')}</h3>
      <p className="text-xs text-[var(--egvox-text-muted)]">{id ? 'Dibuka oleh' : 'Opened by'} {d.opener_role} · {fmtDate(d.created_at)} · {id ? 'banding' : 'appeals'} {d.appeal_count}/1</p></div>
      <span className="flex items-center gap-2"><StatusPill value={d.status} />{onClose && <button type="button" className={secondaryBtn} onClick={onClose}>{id ? 'Tutup' : 'Close'}</button>}</span></div>
    <Notice error={error} notice={notice} />
    <p className="whitespace-pre-wrap text-sm">{d.claim}</p>
    <ul className="text-xs">{d.items.map((i) => <li key={i.id}>{i.title} · {id ? 'keputusan awal' : 'original'} {i.original_decision || '—'}{i.reason_codes?.length ? ' (' + i.reason_codes.join(', ') + ')' : ''} · {id ? 'sekarang' : 'now'} {i.status}</li>)}</ul>
    {d.decision_outcome && <p className="rounded-lg bg-[var(--egvox-bg-subtle)] p-2 text-xs"><strong>{id ? 'Keputusan' : 'Decision'}: {d.decision_outcome}</strong>{d.decision_rationale ? ' — ' + d.decision_rationale : ''}</p>}
    {d.adjustment && <p className="text-xs">{id ? 'Penyesuaian finansial' : 'Financial adjustment'}: {d.adjustment.direction} {formatMinor(d.adjustment.gross_minor, d.adjustment.currency, locale)} gross / {formatMinor(d.adjustment.net_minor, d.adjustment.currency, locale)} net · {d.adjustment.payment_status}{d.adjustment.payment_status_reason ? ' · ' + d.adjustment.payment_status_reason : ''}</p>}
    <ol className="space-y-1 border-l-2 border-[var(--egvox-border-default)] pl-3 text-xs">{d.events.map((e) => <li key={e.id}><span className="font-semibold">{e.event_type.replaceAll('_', ' ')}</span> · {e.actor_role} · {fmtDate(e.created_at)}{e.statement ? <span className="block whitespace-pre-wrap text-[var(--egvox-text-secondary)]">{e.statement}</span> : null}
      {e.evidence_refs.map((x, n) => <span key={n} className="block font-mono text-[10px] text-[var(--egvox-text-muted)]">{x.type}: {x.value}</span>)}</li>)}</ol>
    {(party || admin) && ['opened', 'evidence_requested', 'under_review', 'appealed'].includes(d.status) && <form className="grid gap-2" onSubmit={(e) => { e.preventDefault(); void act(() => post('/qa/disputes/' + d.id + '/evidence', { statement, evidence_refs: digest ? [{ type: 'document_sha256', value: digest.trim().toLowerCase() }] : [] }), id ? 'Bukti ditambahkan.' : 'Evidence added.'); }}>
      <label className="text-xs font-semibold">{id ? 'Pernyataan bukti terstruktur' : 'Structured evidence statement'}<textarea required minLength={10} maxLength={4000} value={statement} onChange={(e) => setStatement(e.target.value)} className={input + ' min-h-16'} /></label>
      <label className="text-xs font-semibold">{id ? 'SHA-256 dokumen pendukung (opsional)' : 'Supporting document SHA-256 (optional)'}<input pattern="[0-9a-fA-F]{64}" value={digest} onChange={(e) => setDigest(e.target.value)} className={input} /></label>
      <div><button className={secondaryBtn}>{id ? 'Tambah bukti' : 'Add evidence'}</button></div></form>}
    {party && d.status === 'decision_proposed' && !accepted && <div className="flex flex-wrap gap-2">
      <button type="button" className={primaryBtn} onClick={() => void act(() => post('/qa/disputes/' + d.id + '/respond', { action: 'accept', statement: '' }), id ? 'Keputusan diterima.' : 'Decision accepted.')}>{id ? 'Terima keputusan' : 'Accept decision'}</button>
      {d.appeal_count < 1 && <button type="button" className={secondaryBtn} onClick={() => { const why = window.prompt(id ? 'Alasan banding (min. 20 karakter)' : 'Appeal statement (min. 20 characters)'); if (why && why.trim().length >= 20) void act(() => post('/qa/disputes/' + d.id + '/respond', { action: 'appeal', statement: why.trim() }), id ? 'Banding diajukan.' : 'Appeal filed.'); }}>{id ? 'Ajukan banding (sekali)' : 'Appeal (once)'}</button>}</div>}
    {party && d.opener_role === d.viewer_role && ['opened', 'evidence_requested'].includes(d.status) && <button type="button" className={secondaryBtn} onClick={() => void act(() => post('/qa/disputes/' + d.id + '/withdraw', {}), id ? 'Sengketa ditarik.' : 'Dispute withdrawn.')}>{id ? 'Tarik sengketa' : 'Withdraw dispute'}</button>}
    {admin && <div className="space-y-2 border-t border-[var(--egvox-border-default)] pt-3">
      {['opened', 'appealed', 'evidence_requested', 'under_review'].includes(d.status) && <button type="button" className={secondaryBtn} onClick={() => void act(() => post('/admin/disputes/' + d.id + '/assign', {}), id ? 'Ditugaskan ke Anda.' : 'Assigned to you.')}>{id ? 'Tugaskan ke saya' : 'Assign to me'}</button>}
      {d.status === 'under_review' && <button type="button" className={secondaryBtn} onClick={() => { const s = window.prompt(id ? 'Bukti apa yang diminta?' : 'Which evidence is requested?'); if (s && s.trim().length >= 10) void act(() => post('/admin/disputes/' + d.id + '/request-evidence', { statement: s.trim() }), id ? 'Bukti diminta.' : 'Evidence requested.'); }}>{id ? 'Minta bukti' : 'Request evidence'}</button>}
      {d.status === 'under_review' && <form className="grid gap-2" onSubmit={(e) => { e.preventDefault(); void act(() => post('/admin/disputes/' + d.id + '/decision', { outcome: decision.outcome, rationale: decision.rationale, item_ids: decision.outcome === 'upheld' ? [] : decision.outcome === 'overturned' ? d.items.map((i) => i.id) : decision.items }, true), id ? 'Keputusan diusulkan.' : 'Decision proposed.'); }}>
        <label className="text-xs font-semibold">{id ? 'Hasil' : 'Outcome'}<select value={decision.outcome} onChange={(e) => setDecision({ ...decision, outcome: e.target.value })} className={input}><option value="upheld">{statusLabel('upheld', locale)}</option><option value="overturned">{statusLabel('overturned', locale)}</option><option value="partially_overturned">{statusLabel('partially_overturned', locale)}</option></select></label>
        {decision.outcome === 'partially_overturned' && <div className="text-xs">{d.items.map((i) => <label key={i.id} className="flex items-center gap-2"><input type="checkbox" checked={decision.items.includes(i.id)} onChange={(e) => setDecision({ ...decision, items: e.target.checked ? [...decision.items, i.id] : decision.items.filter((x) => x !== i.id) })} />{i.title}</label>)}</div>}
        <label className="text-xs font-semibold">{id ? 'Pertimbangan (min. 20 karakter)' : 'Rationale (min. 20 characters)'}<textarea required minLength={20} maxLength={4000} value={decision.rationale} onChange={(e) => setDecision({ ...decision, rationale: e.target.value })} className={input + ' min-h-16'} /></label>
        <div><button className={primaryBtn}>{d.appeal_count ? (id ? 'Putuskan banding (final)' : 'Decide appeal (final)') : (id ? 'Usulkan keputusan' : 'Propose decision')}</button></div></form>}</div>}
  </section>;
};

const OpenDisputeForm: React.FC<{ wo: WoQa; onDone: () => void }> = ({ wo, onDone }) => {
  const { locale } = useAppState(); const id = locale === 'id';
  const [reviewId, setReviewId] = useState(''); const [category, setCategory] = useState(wo.viewer_role === 'organization' ? 'acceptance' : 'rejection');
  const [claim, setClaim] = useState(''); const [items, setItems] = useState<string[]>([]); const [error, setError] = useState(''); const [detail, setDetail] = useState<Review | null>(null);
  useEffect(() => { if (!reviewId) return; let active = true; void egvoxApi<Review>('/qa/reviews/' + reviewId).then((x) => { if (active) setDetail(x); }).catch(() => undefined); return () => { active = false; }; }, [reviewId]);
  const want = category === 'rejection' ? 'rejected' : category === 'rework_request' ? 'rework' : category === 'acceptance' ? 'accepted' : null;
  const reviews = wo.reviews.filter((r) => (category === 'review_delay' ? r.overdue : r.status === 'finalized'));
  const categories = wo.viewer_role === 'organization' ? ['acceptance', 'other'] : ['rejection', 'rework_request', 'review_delay', 'other'];
  return <form className="grid gap-2 rounded-xl border border-[var(--egvox-border-default)] p-3" onSubmit={async (e) => { e.preventDefault(); setError('');
    try { await post('/qa/disputes', { review_id: reviewId, category, claim, item_ids: category === 'review_delay' ? [] : items }, true); onDone(); } catch (err) { setError(errorText(err, (id?'Tidak dapat membuka sengketa':'Unable to open dispute'))); } }}>
    <h3 className="text-sm font-semibold">{id ? 'Ajukan sengketa QA' : 'Open a QA dispute'}</h3><Notice error={error} />
    <div className="grid gap-2 md:grid-cols-2"><label className="text-xs font-semibold">{id ? 'Kategori' : 'Category'}<select value={category} onChange={(e) => { setCategory(e.target.value); setItems([]); setReviewId(''); setDetail(null); }} className={input}>{categories.map((c) => <option key={c} value={c}>{c.replace('_', ' ')}</option>)}</select></label>
      <label className="text-xs font-semibold">Batch<select required value={reviewId} onChange={(e) => { setReviewId(e.target.value); setItems([]); }} className={input}><option value="">—</option>{reviews.map((r) => <option key={r.id} value={r.id}>Milestone {r.milestone_sequence} · {fmtDate(r.submitted_at)}</option>)}</select></label></div>
    {detail && category !== 'review_delay' && <div className="text-xs">{detail.items.filter((i) => i.active && (!want || i.status === want)).map((i) => <label key={i.id} className="flex items-center gap-2"><input type="checkbox" checked={items.includes(i.id)} onChange={(e) => setItems(e.target.checked ? [...items, i.id] : items.filter((x) => x !== i.id))} />{i.title} · {i.status}</label>)}</div>}
    <label className="text-xs font-semibold">{id ? 'Klaim (min. 20 karakter)' : 'Claim (min. 20 characters)'}<textarea required minLength={20} maxLength={4000} value={claim} onChange={(e) => setClaim(e.target.value)} className={input + ' min-h-16'} /></label>
    <div><button className={primaryBtn} disabled={!reviewId || (category !== 'review_delay' && !items.length)}>{id ? 'Ajukan sengketa' : 'Open dispute'}</button></div></form>;
};

// ------------------------------------------------------------------------------------------ Work Order section
export const WorkOrderQaSection: React.FC<{ workOrderId: string }> = ({ workOrderId }) => {
  const { locale } = useAppState(); const id = locale === 'id';
  const [qa, setQa] = useState<WoQa | null>(null); const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const [milestone, setMilestone] = useState(''); const [selected, setSelected] = useState<string[]>([]); const [openReview, setOpenReview] = useState(''); const [openDispute, setOpenDispute] = useState(''); const [disputeForm, setDisputeForm] = useState(false);
  const load = useCallback(() => egvoxApi<WoQa>('/work-orders/' + workOrderId + '/qa'), [workOrderId]);
  const refresh = useCallback(async () => { try { setQa(await load()); } catch (e) { setError(errorText(e, (id?'Tidak dapat memuat QA':'Unable to load QA'))); } }, [id, load]);
  useEffect(() => { let active = true; void load().then((x) => { if (active) { setQa(x); setMilestone(x.milestones[0]?.id || ''); } }).catch((e) => { if (active) setError(errorText(e, (id?'Tidak dapat memuat QA':'Unable to load QA'))); }); return () => { active = false; }; }, [id, load]);
  const act = async (fn: () => Promise<unknown>, ok: string) => { setError(''); setNotice(''); try { await fn(); setNotice(ok); await refresh(); } catch (e) { setError(errorText(e, (id?'Aksi gagal':'Action failed'))); } };
  if (!qa) return error ? <section className={card}><h2 className="font-bold">Data QA</h2><Notice error={error} /></section> : <LoadingBlock />;
  const cur = qa.work_order.currency; const contributor = qa.viewer_role === 'contributor'; const org = qa.viewer_role === 'organization';
  return <section className={card + ' space-y-4'}>
    <div><h2 className="font-bold">{id ? 'Data QA & penerimaan' : 'Data QA & acceptance'}</h2>
      <p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{id ? `Basis ${qa.terms.price_basis} (${qa.terms.unit_basis}) · volume ${qa.terms.volume} ${qa.terms.units} · batas revisi ${qa.terms.revision_limit} · SLA review ${qa.terms.review_sla_hours} jam. Unit yang diterima dirilis meski file lain perlu rework, ditolak, atau disengketakan.`
        : `Basis ${qa.terms.price_basis} (${qa.terms.unit_basis}) · volume ${qa.terms.volume} ${qa.terms.units} · revision limit ${qa.terms.revision_limit} · review SLA ${qa.terms.review_sla_hours} h. Accepted units are released even when other files need rework, are rejected or are disputed.`}</p></div>
    <Notice error={error} notice={notice} />
    <div className="grid gap-3 sm:grid-cols-3">
      <div className="rounded-xl border border-[var(--egvox-border-default)] p-3"><p className="text-[11px] text-[var(--egvox-text-muted)]">{id ? 'Unit diterima' : 'Accepted units'}</p><p className="text-lg font-bold tabular-nums">{(qa.totals.accepted_units_milli / 1000).toLocaleString()}</p></div>
      <div className="rounded-xl border border-[var(--egvox-border-default)] p-3"><p className="text-[11px] text-[var(--egvox-text-muted)]">{id ? 'Gross teralokasi' : 'Allocated gross'}</p><p className="text-lg font-bold tabular-nums">{formatMinor(qa.totals.allocated_gross_minor, cur, locale)}</p></div>
      <div className="rounded-xl border border-[var(--egvox-border-default)] p-3"><p className="text-[11px] text-[var(--egvox-text-muted)]">{id ? 'Net dirilis ke payable' : 'Net released to payable'}</p><p className="text-lg font-bold tabular-nums">{formatMinor(qa.totals.released_net_minor, cur, locale)}</p></div></div>
    <ul className="text-xs">{qa.milestones.map((m) => <li key={m.id} className="flex justify-between gap-2"><span>{m.sequence}. {m.title}</span><span className="tabular-nums">{formatMinor(m.released_minor, m.currency, locale)} / {formatMinor(m.amount_minor, m.currency, locale)}</span></li>)}</ul>
    {contributor && <div className="rounded-xl border border-[var(--egvox-border-default)] p-3"><h3 className="text-sm font-semibold">{id ? 'Kirim batch untuk review' : 'Submit a batch for review'}</h3>
      {qa.eligible_files.length ? <form className="mt-2 grid gap-2" onSubmit={(e) => { e.preventDefault(); void act(async () => { await post('/work-orders/' + workOrderId + '/qa/reviews', { milestone_id: milestone, media_file_ids: selected }, true); setSelected([]); }, id ? 'Batch dikirim ke QA.' : 'Batch submitted to QA.'); }}>
        <label className="text-xs font-semibold">Milestone<select value={milestone} onChange={(e) => setMilestone(e.target.value)} className={input}>{qa.milestones.map((m) => <option key={m.id} value={m.id}>{m.sequence}. {m.title}</option>)}</select></label>
        <div className="text-xs">{qa.eligible_files.map((f) => <label key={f.media_file_id} className="flex items-center gap-2 py-0.5"><input type="checkbox" checked={selected.includes(f.media_file_id)} onChange={(e) => setSelected(e.target.checked ? [...selected, f.media_file_id] : selected.filter((x) => x !== f.media_file_id))} />{f.title} · v{f.version} · {f.width && f.height ? `${f.width}×${f.height}` : '—'} · {f.duration_ms ? Math.round(f.duration_ms / 1000) + ' s' : '—'}{f.reworks_used ? ` · ${id ? 'revisi' : 'reworks'} ${f.reworks_used}/${qa.terms.revision_limit}` : ''}</label>)}</div>
        <div><button className={primaryBtn} disabled={!selected.length || !milestone}>{id ? 'Kirim ke QA' : 'Submit to QA'}</button></div></form>
      : <p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{id ? 'Belum ada file tervalidasi teknis yang siap direview.' : 'No technically validated files are ready for review.'}</p>}</div>}
    <div><h3 className="text-sm font-semibold">{id ? 'Batch review' : 'Review batches'}</h3>
      <ReviewRows items={qa.reviews} id={id} onOpen={(r) => setOpenReview(openReview === r.id ? '' : r.id)}
        onClaim={org ? (r) => void act(async () => { await post('/qa/reviews/' + r.id + '/assignments', { reviewer_type: 'vendor_reviewer' }); setOpenReview(r.id); }, id ? 'Anda menjadi reviewer batch ini.' : 'You are now the reviewer of this batch.') : undefined} />
      {contributor && qa.reviews.filter((r) => r.status === 'submitted').map((r) => <button key={r.id} type="button" className={secondaryBtn + ' mr-2 mt-2'} onClick={() => void act(() => post('/qa/reviews/' + r.id + '/withdraw', {}), id ? 'Batch ditarik.' : 'Batch withdrawn.')}>{id ? 'Tarik batch' : 'Withdraw batch'} · M{r.milestone_sequence}</button>)}</div>
    {openReview && <QaReviewWorkspace reviewId={openReview} onChanged={() => void refresh()} onClose={() => setOpenReview('')} />}
    <div><h3 className="text-sm font-semibold">{id ? 'Bukti penerimaan & kelayakan pembayaran' : 'Acceptance evidence & payment eligibility'}</h3>
      <RecordRows items={qa.acceptance_records} locale={locale} onRetry={(r) => void act(() => post('/qa/acceptance-records/' + r.id + '/retry-release', {}), id ? 'Rilis dicoba ulang.' : 'Release retried.')} /></div>
    <div><div className="flex flex-wrap items-center justify-between gap-2"><h3 className="text-sm font-semibold">{id ? 'Sengketa' : 'Disputes'}</h3>
      {(contributor || org) && <button type="button" className={secondaryBtn} onClick={() => setDisputeForm(!disputeForm)}>{disputeForm ? (id ? 'Batal' : 'Cancel') : (id ? 'Ajukan sengketa' : 'Open dispute')}</button>}</div>
      {disputeForm && <OpenDisputeForm wo={qa} onDone={() => { setDisputeForm(false); setNotice(id ? 'Sengketa diajukan.' : 'Dispute opened.'); void refresh(); }} />}
      <div className="divide-y divide-[var(--egvox-border-default)]">{qa.disputes.map((d) => <div key={d.id} className="flex flex-wrap items-center justify-between gap-2 py-2 text-sm"><span>{d.category.replace('_', ' ')} · {d.opener_role}<span className="block text-xs text-[var(--egvox-text-muted)]">{fmtDate(d.created_at)}{d.decision_outcome ? ' · ' + d.decision_outcome : ''}</span></span>
        <span className="flex items-center gap-2"><StatusPill value={d.status} /><button type="button" className={secondaryBtn} onClick={() => setOpenDispute(openDispute === d.id ? '' : d.id)}>{id ? 'Buka' : 'Open'}</button></span></div>)}
        {!qa.disputes.length && <p className="py-2 text-xs text-[var(--egvox-text-muted)]">{id ? 'Tidak ada sengketa.' : 'No disputes.'}</p>}</div>
      {openDispute && <DisputePanel disputeId={openDispute} onChanged={() => void refresh()} onClose={() => setOpenDispute('')} />}</div>
  </section>;
};

// ------------------------------------------------------------------------------------------------- vendor queue
type WoOption = { id: string; code: string; project_title: string; status: string };
export const VendorQaQueueView: React.FC = () => {
  const { locale } = useAppState(); const id = locale === 'id';
  const [org, setOrg] = useState<{ id: string } | null>(null); const [items, setItems] = useState<ReviewRow[] | null>(null); const [wos, setWos] = useState<WoOption[]>([]);
  const [open, setOpen] = useState(''); const [assign, setAssign] = useState<{ review: string; wo: string }>({ review: '', wo: '' }); const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const load = useCallback(async (orgId: string) => (await egvoxApi<{ items: ReviewRow[] }>('/qa/queues?scope=vendor&status=all&organization_id=' + orgId)).items || [], []);
  useEffect(() => { let active = true; void (async () => { try { const v = await activeVendorOrg(); if (!active) return; if (!v) { setItems([]); return; } setOrg(v);
    const [q, w] = await Promise.all([load(v.id), egvoxApi<{ items: WoOption[] }>('/work-orders?organization_id=' + v.id)]); if (active) { setItems(q); setWos(w.items || []); } } catch (e) { if (active) setError(errorText(e, (id?'Tidak dapat memuat antrean QA':'Unable to load the QA queue'))); } })(); return () => { active = false; }; }, [id, load]);
  const act = async (fn: () => Promise<unknown>, ok: string) => { setError(''); setNotice(''); try { await fn(); setNotice(ok); if (org) setItems(await load(org.id)); } catch (e) { setError(errorText(e, (id?'Aksi gagal':'Action failed'))); } };
  return <section className={card + ' space-y-3'}><h2 className="font-bold">{id ? 'Antrean QA & penerimaan' : 'QA & acceptance queue'}</h2>
    <p className="text-xs text-[var(--egvox-text-muted)]">{id ? 'Ambil review sebagai anggota organisasi, atau tugaskan QA Specialist independen melalui Work Order QA yang didanai. Penugasan yang berkonflik ditolak dan dicatat.' : 'Claim a review as an organization member, or assign an independent QA Specialist through a funded QA Work Order. Conflicting assignments are rejected and recorded.'}</p>
    <Notice error={error} notice={notice} />
    {items === null ? (!error && <LoadingBlock />) : <ReviewRows items={items} id={id} showWo onOpen={(r) => setOpen(open === r.id ? '' : r.id)}
      onClaim={(r) => void act(async () => { await post('/qa/reviews/' + r.id + '/assignments', { reviewer_type: 'vendor_reviewer' }); setOpen(r.id); }, id ? 'Anda menjadi reviewer.' : 'You are now the reviewer.')} />}
    {items && items.some((r) => ['submitted', 'in_review'].includes(r.status) && !r.reviewer_type) && <form className="grid gap-2 md:grid-cols-3" onSubmit={(e) => { e.preventDefault(); void act(() => post('/qa/reviews/' + assign.review + '/assignments', { reviewer_type: 'qa_specialist', qa_work_order_id: assign.wo }), id ? 'QA Specialist ditugaskan.' : 'QA Specialist assigned.'); }}>
      <label className="text-xs font-semibold">Batch<select required value={assign.review} onChange={(e) => setAssign({ ...assign, review: e.target.value })} className={input}><option value="">—</option>{items.filter((r) => ['submitted', 'in_review'].includes(r.status) && !r.reviewer_type).map((r) => <option key={r.id} value={r.id}>{r.work_order_code} · M{r.milestone_sequence}</option>)}</select></label>
      <label className="text-xs font-semibold">{id ? 'Work Order QA Specialist' : 'QA Specialist Work Order'}<select required value={assign.wo} onChange={(e) => setAssign({ ...assign, wo: e.target.value })} className={input}><option value="">—</option>{wos.filter((w) => ['funding_confirmed', 'active'].includes(w.status)).map((w) => <option key={w.id} value={w.id}>{w.code} · {w.project_title}</option>)}</select></label>
      <div className="flex items-end"><button className={secondaryBtn}>{id ? 'Tugaskan QA Specialist' : 'Assign QA Specialist'}</button></div></form>}
    {open && <QaReviewWorkspace reviewId={open} onChanged={() => org && void load(org.id).then(setItems)} onClose={() => setOpen('')} />}
  </section>;
};

// --------------------------------------------------------------------------------------------- freelancer view
export const FreelancerQaView: React.FC = () => {
  const { locale } = useAppState(); const id = locale === 'id';
  const [data, setData] = useState<{ reviews: ReviewRow[]; acceptance_records: Record_[]; qa_assignments: ReviewRow[] } | null>(null); const [open, setOpen] = useState(''); const [error, setError] = useState('');
  const load = useCallback(() => egvoxApi<{ reviews: ReviewRow[]; acceptance_records: Record_[]; qa_assignments: ReviewRow[] }>('/freelancer/qa'), []);
  useEffect(() => { let active = true; void load().then((x) => { if (active) setData(x); }).catch((e) => { if (active) setError(errorText(e, (id?'Tidak dapat memuat status QA':'Unable to load QA status'))); }); return () => { active = false; }; }, [id, load]);
  return <section className={card + ' space-y-3'}><h2 className="font-bold">{id ? 'Status QA & penerimaan saya' : 'My QA & acceptance status'}</h2><Notice error={error} />
    {data === null ? (!error && <LoadingBlock />) : <>
      <ReviewRows items={data.reviews} id={id} showWo onOpen={(r) => { window.location.href = '/work-orders/' + r.work_order_id + '#qa'; }} />
      <h3 className="text-sm font-semibold">{id ? 'Catatan penerimaan' : 'Acceptance records'}</h3><RecordRows items={data.acceptance_records} locale={locale} />
      {data.qa_assignments.length > 0 && <><h3 className="text-sm font-semibold">{id ? 'Penugasan QA Specialist' : 'QA Specialist assignments'}</h3>
        <ReviewRows items={data.qa_assignments} id={id} showWo onOpen={(r) => setOpen(open === r.id ? '' : r.id)} />
        {open && <QaReviewWorkspace reviewId={open} onChanged={() => void load().then(setData)} onClose={() => setOpen('')} />}</>}</>}
  </section>;
};

// ----------------------------------------------------------------------------------------- platform operations
export const PlatformQaView: React.FC = () => {
  const { locale } = useAppState(); const id = locale === 'id';
  const [overview, setOverview] = useState<Record<string, unknown> | null>(null); const [items, setItems] = useState<ReviewRow[] | null>(null); const [codes, setCodes] = useState<ReasonCode[]>([]);
  const [open, setOpen] = useState(''); const [form, setForm] = useState({ code: '', layer: 'content', label_en: '', label_id: '', rework: true, rejected: false }); const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const fetchAll = useCallback(async () => { const [o, q, c] = await Promise.all([egvoxApi<Record<string, unknown>>('/admin/qa/overview'), egvoxApi<{ items: ReviewRow[] }>('/qa/queues?scope=platform'), egvoxApi<{ items: ReasonCode[] }>('/qa/reason-codes?include_inactive=true')]); return { o, q: q.items || [], c: c.items || [] }; }, []);
  useEffect(() => { let active = true; void fetchAll().then((d) => { if (active) { setOverview(d.o); setItems(d.q); setCodes(d.c); } }).catch((e) => { if (active) setError(errorText(e, (id?'Tidak dapat memuat operasi QA':'Unable to load QA operations'))); }); return () => { active = false; }; }, [id, fetchAll]);
  const act = async (fn: () => Promise<unknown>, ok: string) => { setError(''); setNotice(''); try { await fn(); setNotice(ok); const d = await fetchAll(); setOverview(d.o); setItems(d.q); setCodes(d.c); } catch (e) { setError(errorText(e, (id?'Aksi gagal':'Action failed'))); } };
  const counters = overview ? Object.entries(overview).filter(([, v]) => typeof v === 'number') as [string, number][] : [];
  return <div className="space-y-5">
    <section className={card}><h1 className="text-xl font-bold">{id?'Operasi Data QA & penerimaan':'Data QA & acceptance operations'}</h1>
      {counters.length > 0 && <div className="mt-3 grid gap-3 sm:grid-cols-3 lg:grid-cols-5">{counters.map(([k, v]) => <div key={k} className="rounded-xl border border-[var(--egvox-border-default)] p-3"><p className="text-[11px] text-[var(--egvox-text-muted)]">{k.replaceAll('_', ' ')}</p><p className="text-lg font-bold tabular-nums">{v}</p></div>)}</div>}
      {overview && Array.isArray(overview.top_reason_codes) && (overview.top_reason_codes as { code: string; n: number }[]).length > 0 && <p className="mt-3 text-xs text-[var(--egvox-text-secondary)]">{id ? 'Kode alasan teratas (30 hari)' : 'Top reason codes (30 days)'}: {(overview.top_reason_codes as { code: string; n: number }[]).map((r) => `${r.code} (${r.n})`).join(', ')}</p>}</section>
    <Notice error={error} notice={notice} />
    <section className={card}><h2 className="font-bold">{id ? 'Antrean review platform' : 'Platform review queue'}</h2>
      {items === null ? (!error && <LoadingBlock />) : <ReviewRows items={items} id={id} showWo onOpen={(r) => setOpen(open === r.id ? '' : r.id)}
        onClaim={(r) => void act(async () => { await post('/qa/reviews/' + r.id + '/assignments', { reviewer_type: 'platform_qa' }); setOpen(r.id); }, id ? 'Batch diambil.' : 'Batch claimed.')} />}</section>
    {open && <QaReviewWorkspace reviewId={open} onChanged={() => void fetchAll().then((d) => setItems(d.q))} onClose={() => setOpen('')} />}
    <section className={card}><h2 className="font-bold">{id?'Kode alasan QA':'QA reason codes'}</h2>
      <div className="mt-2 divide-y divide-[var(--egvox-border-default)]">{codes.map((c) => <div key={c.code} className="flex flex-wrap items-center justify-between gap-2 py-1.5 text-sm"><span>{id ? c.label_id : c.label_en} <span className="text-xs text-[var(--egvox-text-muted)]">/ {id ? c.label_en : c.label_id} · {c.code} · {c.layer} · {c.decisions.join(', ')}</span></span>
        <span className="flex items-center gap-2"><StatusPill value={c.status} /><button type="button" className={secondaryBtn} onClick={() => void act(() => egvoxApi('/admin/qa/reason-codes/' + c.code, { method: 'PATCH', body: JSON.stringify({ status: c.status === 'active' ? 'inactive' : 'active' }) }), (id?'Kode alasan diperbarui.':'Reason code updated.'))}>{c.status === 'active' ? (id ? 'Nonaktifkan' : 'Deactivate') : (id ? 'Aktifkan' : 'Activate')}</button></span></div>)}</div>
      <form className="mt-3 grid gap-2 md:grid-cols-6" onSubmit={(e) => { e.preventDefault(); void act(() => post('/admin/qa/reason-codes', { code: form.code, layer: form.layer, label_en: form.label_en, label_id: form.label_id, decisions: [...(form.rework ? ['rework'] : []), ...(form.rejected ? ['rejected'] : [])] }), (id?'Kode alasan ditambahkan.':'Reason code added.')); }}>
        <input required placeholder="code" pattern="[a-z0-9_]{3,60}" value={form.code} onChange={(e) => setForm({ ...form, code: e.target.value })} className={input} />
        <select value={form.layer} onChange={(e) => setForm({ ...form, layer: e.target.value })} className={input}>{['technical', 'specification', 'content', 'privacy', 'metadata'].map((l) => <option key={l}>{l}</option>)}</select>
        <input required minLength={3} placeholder="Label (EN)" value={form.label_en} onChange={(e) => setForm({ ...form, label_en: e.target.value })} className={input} />
        <input required minLength={3} placeholder="Label (ID)" value={form.label_id} onChange={(e) => setForm({ ...form, label_id: e.target.value })} className={input} />
        <span className="flex items-center gap-3 text-xs"><label className="flex items-center gap-1"><input type="checkbox" checked={form.rework} onChange={(e) => setForm({ ...form, rework: e.target.checked })} />rework</label><label className="flex items-center gap-1"><input type="checkbox" checked={form.rejected} onChange={(e) => setForm({ ...form, rejected: e.target.checked })} />rejected</label></span>
        <button className={primaryBtn} disabled={!form.rework && !form.rejected}>{id?'Tambah':'Add'}</button></form></section>
  </div>;
};

export const DisputesAdminView: React.FC = () => {
  const { locale } = useAppState(); const id = locale === 'id';
  const [status, setStatus] = useState('open'); const [items, setItems] = useState<DisputeRow[] | null>(null); const [open, setOpen] = useState(''); const [error, setError] = useState('');
  const load = useCallback(async (s: string) => (await egvoxApi<{ items: DisputeRow[] }>('/admin/disputes?status=' + s)).items || [], []);
  useEffect(() => { let active = true; void load(status).then((x) => { if (active) setItems(x); }).catch((e) => { if (active) setError(errorText(e, (id?'Tidak dapat memuat sengketa':'Unable to load disputes'))); }); return () => { active = false; }; }, [id, load, status]);
  return <div className="space-y-5"><section className={card}><div className="flex flex-wrap items-center justify-between gap-2"><h1 className="text-xl font-bold">{id ? 'Sengketa QA & banding' : 'QA disputes & appeals'}</h1>
    <select value={status} onChange={(e) => { setItems(null); setStatus(e.target.value); }} className={input + ' mt-0 w-40'}><option value="open">{statusLabel('open', locale)}</option><option value="resolved">{statusLabel('resolved', locale)}</option><option value="all">{id ? 'semua' : 'all'}</option></select></div>
    <p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{id ? 'Reviewer sengketa harus independen dari kedua pihak; banding diputus oleh orang lain dan bersifat final.' : 'Dispute reviewers must be independent of both parties; an appeal is decided by someone else and is final.'}</p>
    <Notice error={error} />
    {items === null ? (!error && <LoadingBlock />) : <div className="mt-2 divide-y divide-[var(--egvox-border-default)]">{items.map((d) => <div key={d.id} className="flex flex-wrap items-center justify-between gap-2 py-2 text-sm">
      <span><span className="font-semibold">{d.work_order_code} · {d.category.replace('_', ' ')}</span><span className="block text-xs text-[var(--egvox-text-muted)]">{d.opener_role} · {d.items} item(s) · {fmtDate(d.created_at)}{d.assigned_to_me ? ' · ' + (id ? 'ditugaskan ke saya' : 'assigned to me') : ''}</span></span>
      <span className="flex items-center gap-2"><StatusPill value={d.status} /><button type="button" className={secondaryBtn} onClick={() => setOpen(open === d.id ? '' : d.id)}>{id ? 'Buka' : 'Open'}</button></span></div>)}
      {!items.length && <p className="py-3 text-sm text-[var(--egvox-text-muted)]">{id ? 'Tidak ada sengketa.' : 'No disputes.'}</p>}</div>}</section>
    {open && <DisputePanel disputeId={open} admin onChanged={() => void load(status).then(setItems)} onClose={() => setOpen('')} />}</div>;
};
